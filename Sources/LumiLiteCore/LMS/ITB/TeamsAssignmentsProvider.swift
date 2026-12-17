import Foundation
import Observation

public enum TeamsAssignmentsError: LocalizedError, Equatable, Sendable {
    case disabled
    case missingAssignmentsPayload
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .disabled:
            return "Microsoft Teams Assignments sync is currently turned off."
        case .missingAssignmentsPayload:
            return "No Microsoft Teams Assignments payload was intercepted during WebView sync."
        case .invalidJSON(let detail):
            return "Unable to parse Microsoft Teams Assignments JSON: \(detail)"
        }
    }
}

/// Microsoft Teams Assignments LMS provider for ITB students.
/// Because Microsoft Graph `EduAssignments.*` scopes require Entra Tenant Admin Consent,
/// this provider captures assignment JSON safely via an isolated ephemeral `WKWebView`
/// (`forMainFrameOnly: false` to cover `assignments.onenote.com` iframes), saves deadlines
/// to local offline cache, and immediately destroys the `WKWebView`.
@MainActor
@Observable
public final class TeamsAssignmentsProvider: LMSProvider {
    public static let teamsStartURL = URL(string: "https://teams.microsoft.com")!
    public static let cacheSourceID = "teams"
    public static let enabledDefaultsKey = "lumilite.itb.teams.enabled"

    public let campus: CampusProfile
    public let campusID: String = "itb"
    public var providerName: String { "Microsoft Teams" }

    public var isEnabled: Bool {
        didSet {
            userDefaults.set(isEnabled, forKey: Self.enabledDefaultsKey)
        }
    }

    public private(set) var connectionState: CampusConnectionState = .disconnected
    public private(set) var deadlines: [AcademicDeadline] = []
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil

    private let syncEngine: any EphemeralWebSyncRunning
    private let cache: ITBLMSOfflineCache
    private let userDefaults: UserDefaults

    public init(
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback,
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        cache: ITBLMSOfflineCache = ITBLMSOfflineCache(),
        userDefaults: UserDefaults = .standard,
        defaultEnabled: Bool = false
    ) {
        self.campus = campus
        self.syncEngine = syncEngine ?? EphemeralWebSyncEngine()
        self.cache = cache
        self.userDefaults = userDefaults
        if userDefaults.object(forKey: Self.enabledDefaultsKey) != nil {
            self.isEnabled = userDefaults.bool(forKey: Self.enabledDefaultsKey)
        } else {
            self.isEnabled = defaultEnabled
        }
        restoreOfflineState()
    }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    public static func makeSyncRequest() -> EphemeralWebSyncRequest {
        let interceptor = EphemeralWebSyncEngine.fetchXHRInterceptorScript(
            urlPatterns: [
                #"\/education\/me\/assignments"#,
                #"\/education\/classes\/[^/]+\/assignments"#,
                #"assignments\.onenote\.com.*\/assignments"#,
                #"\/assignments(?:\?|$)"#
            ],
            allowedHosts: [
                "teams.microsoft.com",
                "teams.cloud.microsoft",
                "assignments.onenote.com",
                "substrate.office.com"
            ]
        )
        return EphemeralWebSyncRequest(
            title: "Sync Microsoft Teams Assignments (INA)",
            startURL: teamsStartURL,
            allowedHosts: [
                "teams.microsoft.com",
                "teams.cloud.microsoft",
                "assignments.onenote.com",
                "substrate.office.com",
                "login.microsoftonline.com",
                "login.microsoft.com",
                "login.live.com",
                "account.live.com",
                "sso.itb.ac.id",
                "sts.itb.ac.id",
                "statics.teams.cdn.office.net"
            ],
            userScripts: [
                // forMainFrameOnly: false ensures embedded assignments.onenote.com iframes are also intercepted.
                EphemeralUserScript(source: interceptor, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            ],
            completionHostSuffixes: ["teams.microsoft.com", "teams.cloud.microsoft", "assignments.onenote.com", "substrate.office.com"],
            requiredPayloadKeys: ["assignments"],
            timeout: 300
        )
    }

    // MARK: - LMSProvider

    public func connect() async throws {
        if !isEnabled {
            isEnabled = true
        }
        _ = try await fetchDeadlines()
    }

    public func disconnect() async {
        syncEngine.cancel()
        cache.clear(for: Self.cacheSourceID)
        deadlines = []
        lastSyncedAt = nil
        lastError = nil
        connectionState = .disconnected
    }

    public func fetchDeadlines() async throws -> [AcademicDeadline] {
        guard isEnabled else {
            return []
        }

        isSyncing = true
        connectionState = .connecting
        lastError = nil
        defer { isSyncing = false }

        do {
            let result = try await syncEngine.run(request: Self.makeSyncRequest())
            let assignmentPayloads = result.interceptedPayloads.filter {
                $0.key.localizedCaseInsensitiveContains("assignment")
            }.map(\.value)

            guard !assignmentPayloads.isEmpty else {
                throw TeamsAssignmentsError.missingAssignmentsPayload
            }

            var mergedById: [String: AcademicDeadline] = [:]
            for raw in assignmentPayloads {
                guard let data = raw.data(using: .utf8) else { continue }
                if let parsed = try? Self.parseAssignmentsJSON(data, campus: campus) {
                    for item in parsed {
                        mergedById[item.id] = item
                    }
                }
            }

            let sorted = mergedById.values.sorted { lhs, rhs in
                if lhs.isSubmitted != rhs.isSubmitted { return !lhs.isSubmitted }
                if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
                return lhs.title < rhs.title
            }

            let now = Date()
            applySyncedDeadlines(sorted, syncedAt: now)
            return sorted
        } catch {
            lastError = error.localizedDescription
            connectionState = deadlines.isEmpty ? .error(error.localizedDescription) : .connected(accountLabel: "Teams (Cached)")
            throw error
        }
    }

    public func applySyncedDeadlines(
        _ sorted: [AcademicDeadline],
        accountLabel: String = "Teams INA",
        syncedAt: Date = Date()
    ) {
        deadlines = sorted
        lastSyncedAt = syncedAt
        lastError = nil
        connectionState = .connected(accountLabel: accountLabel)
        cache.save(
            ITBLMSCachePayload(
                sourceID: Self.cacheSourceID,
                accountLabel: accountLabel,
                fullName: nil,
                deadlines: sorted,
                syncedAt: syncedAt
            )
        )
    }

    // MARK: - Pure Parser (Unit-Testable)

    /// Parses Microsoft Graph-style `{ "value": [...] }` and Teams web `{ "assignments": [...] }` JSON payloads.
    public static func parseAssignmentsJSON(
        _ data: Data,
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback
    ) throws -> [AcademicDeadline] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw TeamsAssignmentsError.invalidJSON("Payload is not valid JSON.")
        }

        let items: [[String: Any]]
        if let dict = root as? [String: Any] {
            if let value = dict["value"] as? [[String: Any]] {
                items = value
            } else if let assignments = dict["assignments"] as? [[String: Any]] {
                items = assignments
            } else if let dataArr = dict["data"] as? [[String: Any]] {
                items = dataArr
            } else {
                throw TeamsAssignmentsError.invalidJSON("Expected 'value' or 'assignments' array.")
            }
        } else if let arr = root as? [[String: Any]] {
            items = arr
        } else {
            throw TeamsAssignmentsError.invalidJSON("Unsupported JSON root shape.")
        }

        let isoWithFractional = ISO8601DateFormatter()
        isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStandard = ISO8601DateFormatter()
        isoStandard.formatOptions = [.withInternetDateTime]

        var results: [AcademicDeadline] = []
        for item in items {
            let rawId = (item["id"] as? String) ?? (item["assignmentId"] as? String) ?? ""
            let title = ((item["displayName"] as? String) ?? (item["title"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawId.isEmpty, !title.isEmpty else { continue }

            let dueStr = (item["dueDateTime"] as? String) ?? (item["dueDate"] as? String) ?? ""
            guard let dueDate = isoWithFractional.date(from: dueStr)
                ?? isoStandard.date(from: dueStr)
                ?? EdunexRESTClient.parseEdunexTimestamp(dueStr) else {
                continue
            }

            let courseName = ((item["className"] as? String)
                ?? (item["courseName"] as? String)
                ?? (item["classDisplayName"] as? String)
                ?? "Microsoft Teams").trimmingCharacters(in: .whitespacesAndNewlines)
            let courseCode = ((item["courseCode"] as? String) ?? (item["classCode"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let status = parseTeamsStatus(from: item)
            let webURL = ((item["webUrl"] as? String) ?? (item["url"] as? String)).flatMap { URL(string: $0) }

            results.append(
                AcademicDeadline(
                    id: "itb-teams-\(rawId)",
                    campus: campus,
                    courseCode: courseCode,
                    courseName: courseName,
                    title: title,
                    dueDate: dueDate,
                    submissionStatus: status,
                    sourceURL: webURL
                )
            )
        }

        return results.sorted { lhs, rhs in
            if lhs.isSubmitted != rhs.isSubmitted { return !lhs.isSubmitted }
            if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
            return lhs.title < rhs.title
        }
    }

    private static func parseTeamsStatus(from item: [String: Any]) -> AcademicSubmissionStatus {
        var rawStatus: String? = (item["submissionStatus"] as? String) ?? (item["status"] as? String)
        if let submissions = item["submissions"] as? [[String: Any]],
           let firstSubStatus = submissions.first?["status"] as? String {
            rawStatus = firstSubStatus
        }

        switch (rawStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "returned", "graded":
            return .graded
        case "submitted", "turnedin", "turned_in", "completed":
            return .submitted
        case "working", "draft", "inprogress", "in_progress":
            return .draft
        default:
            return .notSubmitted
        }
    }

    private func restoreOfflineState() {
        if let cached = cache.load(for: Self.cacheSourceID) {
            deadlines = cached.deadlines
            lastSyncedAt = cached.syncedAt
            connectionState = .connected(accountLabel: cached.accountLabel)
        }
    }
}
