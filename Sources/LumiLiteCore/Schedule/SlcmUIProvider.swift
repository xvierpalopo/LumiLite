import Foundation
import Observation

public enum SlcmScheduleError: LocalizedError, Equatable, Sendable {
    case missingSchedulePayload
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .missingSchedulePayload:
            return "SLCM schedule payload was not intercepted during WebView sync."
        case .invalidJSON(let detail):
            return "Unable to parse SLCM schedule JSON: \(detail)"
        }
    }
}

private struct SlcmStoredSession: Codable, Sendable {
    let accountLabel: String
    let cookies: [CapturedCookie]
    let savedAt: Date
}

/// Universitas Indonesia SLCM schedule provider (Phase 2B).
/// Signs in via SSO UI CAS v2 inside an ephemeral `WKWebView`, intercepts
/// `/course-plan/me/schedule` & `/course-plan/me/classes`, stores session cookies
/// in macOS Keychain, and caches parsed `[ClassSession]` offline in Application Support.
@MainActor
@Observable
public final class SlcmUIProvider: ScheduleProvider, CampusIdentifiable {
    public static let schedulePageURL = URL(string: "https://slcm.ui.ac.id/akademik/course-plan/view-schedule")!
    public static let keychainService = "com.lumilite.schedule.ui.slcm"
    public static let keychainAccount = "session"

    public let campus: CampusProfile = .ui
    public let campusID: String = "ui"
    public var providerName: String { "SLCM" }

    public private(set) var connectionState: CampusConnectionState = .disconnected
    public private(set) var cachedSessions: [ClassSession] = []
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil

    private let syncEngine: any EphemeralWebSyncRunning
    private let credentialStore: any ScheduleCredentialStore
    private let cache: ScheduleOfflineCache

    private let credentialRestore: CampusCredentialRestore
    /// Background Keychain read started by `init` (`.background` only); tests await it.
    public private(set) var credentialRestoreTask: Task<Void, Never>?
    public func waitForCredentialRestore() async { await credentialRestoreTask?.value }

    public init(
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        credentialStore: any ScheduleCredentialStore = KeychainScheduleCredentialStore(),
        cache: ScheduleOfflineCache = ScheduleOfflineCache(),
        credentialRestore: CampusCredentialRestore = .immediate
    ) {
        self.syncEngine = syncEngine ?? EphemeralWebSyncEngine()
        self.credentialStore = credentialStore
        self.cache = cache
        self.credentialRestore = credentialRestore
        restoreOfflineState()
    }

    public static func makeSyncRequest() -> EphemeralWebSyncRequest {
        let interceptor = EphemeralWebSyncEngine.fetchXHRInterceptorScript(
            urlPatterns: [
                #"\/course-plan\/me\/schedule(?:[?#]|$)"#,
                #"\/course-plan\/me\/classes(?:[?#]|$)"#
            ],
            allowedHosts: ["slcm.ui.ac.id"]
        )
        return EphemeralWebSyncRequest(
            title: "Sync SLCM Schedule (SSO UI)",
            startURL: schedulePageURL,
            allowedHosts: UnifiedCampusSSOSyncService.uiSSOHosts,
            userScripts: [
                EphemeralUserScript(source: interceptor, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            ],
            cookiesTargetURL: schedulePageURL,
            completionHostSuffixes: ["slcm.ui.ac.id"],
            requiredPayloadKeys: ["schedule"],
            timeout: 300
        )
    }

    // MARK: - ScheduleProvider

    public func connect() async throws {
        _ = try await fetchWeeklySchedule()
    }

    public func disconnect() async {
        syncEngine.cancel()
        try? credentialStore.delete(service: Self.keychainService, account: Self.keychainAccount)
        cache.clear(for: campusID)
        cachedSessions = []
        lastSyncedAt = nil
        lastError = nil
        connectionState = .disconnected
    }

    public func fetchWeeklySchedule() async throws -> [ClassSession] {
        isSyncing = true
        connectionState = .connecting
        lastError = nil
        defer { isSyncing = false }

        do {
            let result = try await syncEngine.run(request: Self.makeSyncRequest())

            guard let schedulePayload = result.interceptedPayloads.first(where: {
                $0.key.localizedCaseInsensitiveContains("schedule")
            })?.value, let scheduleData = schedulePayload.data(using: .utf8) else {
                throw SlcmScheduleError.missingSchedulePayload
            }

            let classesData = result.interceptedPayloads.first(where: {
                $0.key.localizedCaseInsensitiveContains("classes")
            })?.value.data(using: .utf8)

            let sessions = try Self.parseSchedule(scheduleData: scheduleData, classesData: classesData)
            let now = Date()
            let accountLabel = "SSO UI"

            if !result.cookies.isEmpty,
               let encoded = try? JSONEncoder().encode(
                   SlcmStoredSession(accountLabel: accountLabel, cookies: result.cookies, savedAt: now)
               ) {
                try? credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
            }

            cachedSessions = sessions
            lastSyncedAt = now
            connectionState = .connected(accountLabel: accountLabel)
            cache.save(
                ScheduleCachePayload(
                    campusID: campusID,
                    providerName: providerName,
                    accountLabel: accountLabel,
                    sessions: sessions,
                    syncedAt: now
                )
            )
            return sessions
        } catch {
            lastError = error.localizedDescription
            connectionState = cachedSessions.isEmpty ? .error(error.localizedDescription) : .connected(accountLabel: "SSO UI (Offline)")
            throw error
        }
    }

    public func applySyncedSessions(
        _ sessions: [ClassSession],
        cookies: [CapturedCookie] = [],
        accountLabel: String = "SSO UI",
        syncedAt: Date = Date()
    ) {
        if !cookies.isEmpty,
           let encoded = try? JSONEncoder().encode(
               SlcmStoredSession(accountLabel: accountLabel, cookies: cookies, savedAt: syncedAt)
           ) {
            try? credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
        }

        cachedSessions = sessions
        lastSyncedAt = syncedAt
        lastError = nil
        connectionState = .connected(accountLabel: accountLabel)
        cache.save(
            ScheduleCachePayload(
                campusID: campusID,
                providerName: providerName,
                accountLabel: accountLabel,
                sessions: sessions,
                syncedAt: syncedAt
            )
        )
    }

    // MARK: - Pure Parser (Unit-Testable)

    /// Parses SLCM `/course-plan/me/schedule` JSON and optionally enriches class labels from `/course-plan/me/classes`.
    public static func parseSchedule(scheduleData: Data, classesData: Data? = nil) throws -> [ClassSession] {
        guard let root = try? JSONSerialization.jsonObject(with: scheduleData) else {
            throw SlcmScheduleError.invalidJSON("Root object is not valid JSON.")
        }

        let rawRows: [[String: Any]]
        if let dict = root as? [String: Any], let dataArr = dict["data"] as? [[String: Any]] {
            rawRows = dataArr
        } else if let arr = root as? [[String: Any]] {
            rawRows = arr
        } else {
            throw SlcmScheduleError.invalidJSON("Expected 'data' array in SLCM schedule response.")
        }

        var classNameByCourse: [String: String] = [:]
        if let classesData,
           let classRoot = try? JSONSerialization.jsonObject(with: classesData) {
            let classRows: [[String: Any]]
            if let dict = classRoot as? [String: Any], let arr = dict["data"] as? [[String: Any]] {
                classRows = arr
            } else if let arr = classRoot as? [[String: Any]] {
                classRows = arr
            } else {
                classRows = []
            }
            for item in classRows {
                let cName = (item["course_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let clsName = (item["class_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !cName.isEmpty && !clsName.isEmpty {
                    classNameByCourse[cName.lowercased()] = clsName
                }
            }
        }

        var sessions: [ClassSession] = []
        for (idx, row) in rawRows.enumerated() {
            let rawCourseName = (row["course_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawCourseName.isEmpty else { continue }

            let weekday: Int
            if let dayCode = (row["day_code"] as? NSNumber)?.intValue, (1...7).contains(dayCode) {
                // SLCM day_code: 1 = Mon .. 6 = Sat, 7 = Sun -> Foundation Calendar: 1 = Sun, 2 = Mon .. 7 = Sat
                weekday = (dayCode % 7) + 1
            } else if let dayStr = (row["day_name"] as? String) ?? (row["day"] as? String),
                      let parsedDay = CampusIDResolver.parseIndonesianWeekday(dayStr) {
                weekday = parsedDay
            } else {
                continue
            }

            guard let startStr = row["start_time"] as? String,
                  let endStr = row["end_time"] as? String,
                  let start = CampusIDResolver.parseTimeToken(startStr),
                  let end = CampusIDResolver.parseTimeToken(endStr) else {
                continue
            }

            let courseCode = (row["course_code"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let room = ((row["room"] as? String)
                ?? (row["room_name"] as? String)
                ?? (row["ruang"] as? String)
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            let directClass = (row["class_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let enrichedClass = directClass.isEmpty ? (classNameByCourse[rawCourseName.lowercased()] ?? "") : directClass
            let displayName = (!enrichedClass.isEmpty && !rawCourseName.localizedCaseInsensitiveContains(enrichedClass))
                ? "\(rawCourseName) (\(enrichedClass))"
                : rawCourseName

            let lecturer: String
            if let lec = row["lecturer"] as? String {
                lecturer = lec.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let lecs = row["lecturers"] as? [String] {
                lecturer = lecs.joined(separator: ", ")
            } else {
                lecturer = ""
            }

            let id = "ui-slcm-\(weekday)-\(start.hour)\(start.minute)-\(courseCode.isEmpty ? String(idx) : courseCode)"
            sessions.append(
                ClassSession(
                    id: id,
                    campus: .ui,
                    courseCode: courseCode,
                    courseName: displayName,
                    weekday: weekday,
                    startHour: start.hour,
                    startMinute: start.minute,
                    endHour: end.hour,
                    endMinute: end.minute,
                    location: room,
                    lecturer: lecturer
                )
            )
        }

        return sessions.sorted { lhs, rhs in
            if lhs.weekday != rhs.weekday { return lhs.weekday < rhs.weekday }
            if lhs.startHour != rhs.startHour { return lhs.startHour < rhs.startHour }
            if lhs.startMinute != rhs.startMinute { return lhs.startMinute < rhs.startMinute }
            return lhs.courseName < rhs.courseName
        }
    }

    // MARK: - Offline Restore

    private func restoreOfflineState() {
        if let cached = cache.load(for: campusID) {
            cachedSessions = cached.sessions
            lastSyncedAt = cached.syncedAt
            connectionState = .connected(accountLabel: cached.accountLabel)
            return
        }
        let store = credentialStore
        let service = Self.keychainService
        let account = Self.keychainAccount
        let read: @Sendable () -> Data? = { try? store.load(service: service, account: account) }
        let apply: (Data?) -> Void = { [weak self] data in
            guard let self, let data, let stored = try? JSONDecoder().decode(SlcmStoredSession.self, from: data) else { return }
            self.connectionState = .connected(accountLabel: stored.accountLabel)
        }
        guard credentialRestore == .background else { return apply(read()) }
        let initial = connectionState
        credentialRestoreTask = Task { [weak self] in
            let data = await CampusKeychainRead.offMain(read)
            guard let self, self.connectionState == initial else { return }
            apply(data)
        }
    }
}
