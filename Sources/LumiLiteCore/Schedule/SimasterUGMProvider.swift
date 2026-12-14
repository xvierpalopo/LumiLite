import Foundation
import Observation

public enum SimasterScheduleError: LocalizedError, Equatable, Sendable {
    case missingScheduleHTML
    case emptySchedule

    public var errorDescription: String? {
        switch self {
        case .missingScheduleHTML:
            return "SIMASTER schedule content was not captured during WebView sync."
        case .emptySchedule:
            return "No class schedule rows were found on the SIMASTER schedule page."
        }
    }
}

private struct SimasterStoredSession: Codable, Sendable {
    let accountLabel: String
    let cookies: [CapturedCookie]
    let savedAt: Date
}

/// Universitas Gadjah Mada SIMASTER schedule provider (Phase 2B).
/// Uses verified endpoints from `ugm-campus-spec.md`:
/// - CAS entrypoint: `https://simaster.ugm.ac.id/ugmfw/signin_simaster/signin_proses`
/// - Schedule page: `https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/`
/// - Schedule content partial: `https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/content/`
@MainActor
@Observable
public final class SimasterUGMProvider: ScheduleProvider, CampusIdentifiable {
    public static let casEntrypointURL = URL(string: "https://simaster.ugm.ac.id/ugmfw/signin_simaster/signin_proses")!
    public static let schedulePageURL = URL(string: "https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/")!
    public static let scheduleContentPath = "/akademik/mhs_jadwal_kuliah/content/"
    public static let keychainService = "com.lumilite.schedule.ugm.simaster"
    public static let keychainAccount = "session"

    public let campus: CampusProfile = .ugm
    public let campusID: String = "ugm"
    public var providerName: String { "SIMASTER" }

    public private(set) var connectionState: CampusConnectionState = .disconnected
    public private(set) var cachedSessions: [ClassSession] = []
    public private(set) var elearningDeadlines: [AcademicDeadline] = []
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil

    private let syncEngine: any EphemeralWebSyncRunning
    private let credentialStore: any ScheduleCredentialStore
    private let cache: ScheduleOfflineCache

    public init(
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        credentialStore: any ScheduleCredentialStore = KeychainScheduleCredentialStore(),
        cache: ScheduleOfflineCache = ScheduleOfflineCache()
    ) {
        self.syncEngine = syncEngine ?? EphemeralWebSyncEngine()
        self.credentialStore = credentialStore
        self.cache = cache
        restoreOfflineState()
    }

    public static func makeSyncRequest() -> EphemeralWebSyncRequest {
        let interceptor = EphemeralWebSyncEngine.fetchXHRInterceptorScript(
            urlPatterns: [
                #"\/akademik\/mhs_jadwal_kuliah\/content\/?"#,
                #"\/elearning\/.*tugas"#
            ]
        )
        let htmlReporter = EphemeralWebSyncEngine.domHTMLReporterScript(
            urlPathContains: "/akademik/mhs_jadwal_kuliah"
        )
        return EphemeralWebSyncRequest(
            title: "Sync SIMASTER Schedule (SSO UGM)",
            startURL: schedulePageURL,
            allowedHosts: ["simaster.ugm.ac.id", "sso.ugm.ac.id"],
            userScripts: [
                EphemeralUserScript(source: interceptor, injectionTime: .atDocumentStart, forMainFrameOnly: true),
                EphemeralUserScript(source: htmlReporter, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            ],
            cookiesTargetURL: schedulePageURL,
            completionHostSuffixes: ["simaster.ugm.ac.id"],
            requiredPayloadKeys: ["mhs_jadwal_kuliah/content"],
            capturePageHTMLOnCompletion: true,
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
        elearningDeadlines = []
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

            let contentHTML = result.interceptedPayloads.first(where: {
                $0.key.localizedCaseInsensitiveContains("mhs_jadwal_kuliah/content")
            })?.value ?? result.pageHTML

            guard let html = contentHTML, !html.isEmpty else {
                throw SimasterScheduleError.missingScheduleHTML
            }

            let sessions = Self.parseScheduleHTML(html)
            if let elearningHTML = result.interceptedPayloads.first(where: {
                $0.key.localizedCaseInsensitiveContains("elearning")
            })?.value {
                elearningDeadlines = Self.parseELearningTasksHTML(elearningHTML)
            }

            let now = Date()
            let accountLabel = "SSO UGM"

            if !result.cookies.isEmpty,
               let encoded = try? JSONEncoder().encode(
                   SimasterStoredSession(accountLabel: accountLabel, cookies: result.cookies, savedAt: now)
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
            connectionState = cachedSessions.isEmpty ? .error(error.localizedDescription) : .connected(accountLabel: "SSO UGM (Offline)")
            throw error
        }
    }

    // MARK: - Pure HTML Parsers (Unit-Testable)

    /// Parses HTML from `/akademik/mhs_jadwal_kuliah/content/` (supporting both day-header grouped tables
    /// and flat row tables with Indonesian weekday names: Senin..Sabtu/Minggu).
    public static func parseScheduleHTML(_ html: String) -> [ClassSession] {
        var sessions: [ClassSession] = []
        var activeWeekday: Int? = nil

        let rowRegex = try? NSRegularExpression(
            pattern: #"<(h[1-6]|tr)\b[^>]*>([\s\S]*?)<\/\1>"#,
            options: [.caseInsensitive]
        )
        let cellRegex = try? NSRegularExpression(
            pattern: #"<(th|td)\b[^>]*>([\s\S]*?)<\/\1>"#,
            options: [.caseInsensitive]
        )
        let timeRangeRegex = try? NSRegularExpression(
            pattern: #"(\d{1,2}[:.]\d{2})\s*(?:-|–|s\/d|sd)\s*(\d{1,2}[:.]\d{2})"#,
            options: [.caseInsensitive]
        )
        let courseCodeRegex = try? NSRegularExpression(
            pattern: #"\b([A-Z]{2,5}[- ]?\d{3,5}[A-Z]?)\b"#
        )

        guard let rowRegex, let cellRegex, let timeRangeRegex else { return [] }
        let nsHTML = html as NSString
        let matches = rowRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        for (rowIdx, match) in matches.enumerated() {
            let tag = nsHTML.substring(with: match.range(at: 1)).lowercased()
            let inner = nsHTML.substring(with: match.range(at: 2))

            if tag.hasPrefix("h") {
                let headingText = CampusIDResolver.stripHTMLTags(inner)
                if let wd = CampusIDResolver.parseIndonesianWeekday(headingText) {
                    activeWeekday = wd
                }
                continue
            }

            let nsInner = inner as NSString
            let cellMatches = cellRegex.matches(in: inner, range: NSRange(location: 0, length: nsInner.length))
            let cells = cellMatches.map { CampusIDResolver.stripHTMLTags(nsInner.substring(with: $0.range(at: 2))) }
            guard !cells.isEmpty else { continue }

            // Check if this row is a pure day section header (e.g. `<th colspan="5">Senin</th>`)
            if cells.count == 1, let wd = CampusIDResolver.parseIndonesianWeekday(cells[0]) {
                activeWeekday = wd
                continue
            }

            // Detect day column if present in the row
            var rowWeekday = activeWeekday
            var dayColumnIndex: Int? = nil
            for (idx, cell) in cells.enumerated() {
                if let wd = CampusIDResolver.parseIndonesianWeekday(cell), cell.count <= 16 {
                    rowWeekday = wd
                    activeWeekday = wd
                    dayColumnIndex = idx
                    break
                }
            }

            // Find time range cell (e.g., "07:30 - 09:10" or "08.00-09.40")
            var timeColumnIndex: Int? = nil
            var parsedStart: (hour: Int, minute: Int)? = nil
            var parsedEnd: (hour: Int, minute: Int)? = nil

            for (idx, cell) in cells.enumerated() {
                let nsCell = cell as NSString
                if let tMatch = timeRangeRegex.firstMatch(in: cell, range: NSRange(location: 0, length: nsCell.length)) {
                    let sStr = nsCell.substring(with: tMatch.range(at: 1))
                    let eStr = nsCell.substring(with: tMatch.range(at: 2))
                    if let s = CampusIDResolver.parseTimeToken(sStr),
                       let e = CampusIDResolver.parseTimeToken(eStr) {
                        timeColumnIndex = idx
                        parsedStart = s
                        parsedEnd = e
                        break
                    }
                }
            }

            guard let weekday = rowWeekday,
                  let start = parsedStart,
                  let end = parsedEnd,
                  let tIdx = timeColumnIndex else {
                continue
            }

            // Remaining non-empty cells (excluding day column, time column, and pure row numbers)
            let remaining = cells.enumerated().compactMap { idx, text -> String? in
                if idx == dayColumnIndex || idx == tIdx { return nil }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { return nil }
                if Int(trimmed) != nil && idx == 0 { return nil } // skip index number column "1", "2", ...
                return trimmed
            }

            guard !remaining.isEmpty else { continue }

            var courseCode = ""
            var courseName = ""
            var location = ""
            var lecturer = ""

            let firstText = remaining[0]
            let nsFirst = firstText as NSString
            if let codeMatch = courseCodeRegex?.firstMatch(in: firstText, range: NSRange(location: 0, length: nsFirst.length)) {
                courseCode = nsFirst.substring(with: codeMatch.range(at: 1))
                let remainderName = firstText
                    .replacingOccurrences(of: courseCode, with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " -–|:"))
                if !remainderName.isEmpty {
                    courseName = remainderName
                    if remaining.count >= 2 { location = remaining[1] }
                    if remaining.count >= 3 { lecturer = remaining[2] }
                } else if remaining.count >= 2 {
                    courseName = remaining[1]
                    if remaining.count >= 3 { location = remaining[2] }
                    if remaining.count >= 4 { lecturer = remaining[3] }
                } else {
                    courseName = firstText
                }
            } else {
                courseName = firstText
                if remaining.count >= 2 { location = remaining[1] }
                if remaining.count >= 3 { lecturer = remaining[2] }
            }

            guard !courseName.isEmpty else { continue }

            let id = "ugm-simaster-\(weekday)-\(start.hour)\(start.minute)-\(courseCode.isEmpty ? String(rowIdx) : courseCode)"
            sessions.append(
                ClassSession(
                    id: id,
                    campus: .ugm,
                    courseCode: courseCode,
                    courseName: courseName,
                    weekday: weekday,
                    startHour: start.hour,
                    startMinute: start.minute,
                    endHour: end.hour,
                    endMinute: end.minute,
                    location: location,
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

    /// Optional best-effort parser for SIMASTER E-Learning task rows (`<tr>` with course, title, ISO/WIB date).
    public static func parseELearningTasksHTML(_ html: String, now: Date = Date()) -> [AcademicDeadline] {
        guard let rowRegex = try? NSRegularExpression(pattern: #"<tr\b[^>]*>([\s\S]*?)<\/tr>"#, options: [.caseInsensitive]),
              let cellRegex = try? NSRegularExpression(pattern: #"<td\b[^>]*>([\s\S]*?)<\/td>"#, options: [.caseInsensitive]),
              let dateRegex = try? NSRegularExpression(pattern: #"(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2})(?::(\d{2}))?"#) else {
            return []
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        var results: [AcademicDeadline] = []
        let nsHTML = html as NSString
        let matches = rowRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        for (idx, match) in matches.enumerated() {
            let inner = nsHTML.substring(with: match.range(at: 1))
            let nsInner = inner as NSString
            let cells = cellRegex
                .matches(in: inner, range: NSRange(location: 0, length: nsInner.length))
                .map { CampusIDResolver.stripHTMLTags(nsInner.substring(with: $0.range(at: 1))) }
            guard cells.count >= 3 else { continue }

            var parsedDate: Date? = nil
            var dateIdx: Int? = nil
            for (cIdx, cell) in cells.enumerated() {
                let nsCell = cell as NSString
                if let dm = dateRegex.firstMatch(in: cell, range: NSRange(location: 0, length: nsCell.length)) {
                    let day = nsCell.substring(with: dm.range(at: 1))
                    let hm = nsCell.substring(with: dm.range(at: 2))
                    let sec = dm.range(at: 3).location != NSNotFound ? nsCell.substring(with: dm.range(at: 3)) : "00"
                    if let dt = formatter.date(from: "\(day)T\(hm):\(sec)+07:00") {
                        parsedDate = dt
                        dateIdx = cIdx
                        break
                    }
                }
            }

            guard let dueDate = parsedDate, let dIdx = dateIdx else { continue }
            let courseName = cells[0]
            let title = cells[1]
            let statusCell = cells.enumerated().first(where: { $0.offset != 0 && $0.offset != 1 && $0.offset != dIdx })?.element.lowercased() ?? ""
            let status: AcademicSubmissionStatus = (statusCell.contains("terkumpul") || statusCell.contains("submitted") || statusCell.contains("selesai"))
                ? .submitted
                : .notSubmitted

            guard !title.isEmpty else { continue }
            _ = now
            results.append(
                AcademicDeadline(
                    id: "ugm-simaster-task-\(idx)-\(Int(dueDate.timeIntervalSince1970))",
                    campus: .ugm,
                    courseCode: "",
                    courseName: courseName,
                    title: title,
                    dueDate: dueDate,
                    submissionStatus: status,
                    sourceURL: URL(string: "https://simaster.ugm.ac.id/elearning/")
                )
            )
        }

        return results.sorted { $0.dueDate < $1.dueDate }
    }

    // MARK: - Offline Restore

    private func restoreOfflineState() {
        if let cached = cache.load(for: campusID) {
            cachedSessions = cached.sessions
            lastSyncedAt = cached.syncedAt
            connectionState = .connected(accountLabel: cached.accountLabel)
            return
        }
        if let data = try? credentialStore.load(service: Self.keychainService, account: Self.keychainAccount),
           let stored = try? JSONDecoder().decode(SimasterStoredSession.self, from: data) {
            connectionState = .connected(accountLabel: stored.accountLabel)
        }
    }
}
