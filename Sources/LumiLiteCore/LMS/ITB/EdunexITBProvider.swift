import Foundation
import Observation

// MARK: - Edunex ITB Errors & DTOs

public enum EdunexClientError: LocalizedError, Equatable, Sendable {
    case missingAccessToken
    case invalidAccessToken
    case unauthorized
    case notStudentAccount
    case networkError(String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .missingAccessToken:
            return "Edunex access token was not found in localStorage.auth."
        case .invalidAccessToken:
            return "Captured Edunex access token is not a valid JWT."
        case .unauthorized:
            return "Edunex session expired (HTTP 401). Please sign in again via Microsoft INA."
        case .notStudentAccount:
            return "Signed-in Edunex account is a lecturer account, not a student account."
        case .networkError(let detail):
            return "Edunex network error: \(detail)"
        case .decodingError(let detail):
            return "Unable to decode Edunex response: \(detail)"
        }
    }
}

public struct EdunexStudentInfo: Equatable, Sendable {
    public let userId: Int
    public let name: String
    public let nim: String

    public init(userId: Int, name: String, nim: String) {
        self.userId = userId
        self.name = name
        self.nim = nim
    }
}

public struct EdunexCourse: Equatable, Sendable {
    public let courseId: Int
    public let relatedCourseIds: [Int]
    public let courseCode: String
    public let courseName: String
    public let classId: Int
    public let className: String
    public let term: String

    public var allCourseIds: [Int] {
        [courseId] + relatedCourseIds
    }

    public init(
        courseId: Int,
        relatedCourseIds: [Int] = [],
        courseCode: String,
        courseName: String,
        classId: Int,
        className: String,
        term: String
    ) {
        self.courseId = courseId
        self.relatedCourseIds = relatedCourseIds
        self.courseCode = courseCode
        self.courseName = courseName
        self.classId = classId
        self.className = className
        self.term = term
    }
}

// MARK: - Edunex Offline Cache (Non-Secret)

public struct ITBLMSCachePayload: Codable, Equatable, Sendable {
    public let sourceID: String
    public let accountLabel: String
    public let fullName: String?
    public let deadlines: [AcademicDeadline]
    public let syncedAt: Date

    public init(
        sourceID: String,
        accountLabel: String,
        fullName: String? = nil,
        deadlines: [AcademicDeadline],
        syncedAt: Date
    ) {
        self.sourceID = sourceID
        self.accountLabel = accountLabel
        self.fullName = fullName
        self.deadlines = deadlines
        self.syncedAt = syncedAt
    }
}

public final class ITBLMSOfflineCache: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.directoryURL = appSupport.appendingPathComponent("LumiLite", isDirectory: true)
        }
    }

    public func fileURL(for sourceID: String) -> URL {
        directoryURL.appendingPathComponent("lms-cache-itb-\(sourceID).json")
    }

    public func save(_ payload: ITBLMSCachePayload) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        let target = fileURL(for: payload.sourceID)
        try? data.write(to: target, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    public func load(for sourceID: String) -> ITBLMSCachePayload? {
        guard let data = try? Data(contentsOf: fileURL(for: sourceID)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ITBLMSCachePayload.self, from: data)
    }

    public func clear(for sourceID: String) {
        try? FileManager.default.removeItem(at: fileURL(for: sourceID))
    }
}

// MARK: - Edunex REST Client (`api-edunex.cognisia.id`)

public struct EdunexRESTClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://api-edunex.cognisia.id")!

    public let baseURL: URL
    public let campus: CampusProfile
    private let transport: any URLDataTransport

    public init(
        baseURL: URL = defaultBaseURL,
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback,
        transport: any URLDataTransport = URLSession.shared
    ) {
        self.baseURL = baseURL
        self.campus = campus
        self.transport = transport
    }

    public func fetchMe(token: String) async throws -> EdunexStudentInfo {
        let data = try await get(path: "/login/me", queryItems: [], token: token)
        return try Self.parseLoginMe(data)
    }

    public func fetchCourses(token: String) async throws -> [EdunexCourse] {
        let data = try await get(path: "/course/presences/list", queryItems: [], token: token)
        return try Self.parseCourses(data)
    }

    public func fetchTasks(token: String, course: EdunexCourse) async throws -> [AcademicDeadline] {
        var all: [AcademicDeadline] = []
        for cid in course.allCourseIds {
            let data = try await get(
                path: "/course/tasks",
                queryItems: [
                    URLQueryItem(name: "filter[course_id][is]", value: String(cid)),
                    URLQueryItem(name: "page[limit]", value: "0")
                ],
                token: token
            )
            let parsed = try Self.parseTasks(
                data,
                courseId: cid,
                courseCode: course.courseCode,
                courseName: course.courseName,
                campus: campus
            )
            all.append(contentsOf: parsed)
        }
        return all
    }

    public func fetchExams(token: String, course: EdunexCourse) async throws -> [AcademicDeadline] {
        var all: [AcademicDeadline] = []
        for cid in course.allCourseIds {
            let data = try await get(
                path: "/exam/exams",
                queryItems: [
                    URLQueryItem(name: "filter[course_id][is]", value: String(cid)),
                    URLQueryItem(name: "page[limit]", value: "0")
                ],
                token: token
            )
            let parsed = try Self.parseExams(
                data,
                courseId: cid,
                courseCode: course.courseCode,
                courseName: course.courseName,
                campus: campus
            )
            all.append(contentsOf: parsed)
        }
        return all
    }

    public func fetchAllDeadlines(token: String) async throws -> [AcademicDeadline] {
        let courses = try await fetchCourses(token: token)
        var byID: [String: AcademicDeadline] = [:]

        for course in courses {
            let tasks = try await fetchTasks(token: token, course: course)
            for item in tasks {
                byID[item.id] = item
            }
            if let exams = try? await fetchExams(token: token, course: course) {
                for exam in exams {
                    byID[exam.id] = exam
                }
            }
        }

        return byID.values.sorted { lhs, rhs in
            if lhs.isSubmitted != rhs.isSubmitted { return !lhs.isSubmitted }
            if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
            return lhs.title < rhs.title
        }
    }

    private func get(path: String, queryItems: [URLQueryItem], token: String) async throws -> Data {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))), resolvingAgainstBaseURL: false)
        if !queryItems.isEmpty {
            comps?.queryItems = queryItems
        }
        guard let url = comps?.url else {
            throw EdunexClientError.networkError("Invalid Edunex request URL for \(path).")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport.data(for: request)
        } catch {
            throw EdunexClientError.networkError(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 {
                throw EdunexClientError.unauthorized
            }
            if !(200...299).contains(http.statusCode) {
                throw EdunexClientError.networkError("Edunex returned HTTP \(http.statusCode).")
            }
        }

        return data
    }

    // MARK: - Pure Parsers (Unit-Testable)

    /// Extracts `accessToken` from Edunex `localStorage.auth` JSON and validates JWT structure.
    public static func extractAccessToken(fromLocalStorageAuthJSON raw: String) throws -> String {
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = (dict["accessToken"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            throw EdunexClientError.missingAccessToken
        }
        guard isLikelyJWT(token) else {
            throw EdunexClientError.invalidAccessToken
        }
        return token
    }

    public static func isLikelyJWT(_ token: String) -> Bool {
        let parts = token.split(separator: ".")
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty }
    }

    public static func parseLoginMe(_ data: Data) throws -> EdunexStudentInfo {
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EdunexClientError.decodingError("Invalid /login/me JSON.")
        }
        let level = (dict["level"] as? String ?? "").uppercased()
        let code = (dict["code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if level == "LECTURER" && (code == nil || code?.isEmpty == true) {
            throw EdunexClientError.notStudentAccount
        }

        guard let userId = intValue(dict["id"]),
              let nim = code, !nim.isEmpty else {
            throw EdunexClientError.decodingError("Missing student id or NIM in /login/me.")
        }
        let name = (dict["name"] as? String ?? nim).trimmingCharacters(in: .whitespacesAndNewlines)
        return EdunexStudentInfo(userId: userId, name: name, nim: nim)
    }

    public static func parseCourses(_ data: Data) throws -> [EdunexCourse] {
        let rawList: [[String: Any]]
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            rawList = arr
        } else if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = dict["data"] as? [[String: Any]] {
            rawList = arr
        } else {
            throw EdunexClientError.decodingError("Invalid /course/presences/list payload.")
        }

        let parentSuffixPattern = #"\s*\[Parent Class\]\s*$"#
        let sorted = rawList.sorted { lhs, rhs in
            let lName = lhs["courses_name"] as? String ?? ""
            let rName = rhs["courses_name"] as? String ?? ""
            let lParent = lName.range(of: parentSuffixPattern, options: [.regularExpression, .caseInsensitive]) != nil
            let rParent = rName.range(of: parentSuffixPattern, options: [.regularExpression, .caseInsensitive]) != nil
            return (!lParent && rParent)
        }

        var grouped: [String: EdunexCourse] = [:]
        for item in sorted {
            guard let courseId = intValue(item["course_id"]),
                  let courseCode = (item["course_code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !courseCode.isEmpty else {
                continue
            }
            let rawName = (item["courses_name"] as? String ?? courseCode).trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanName = rawName.replacingOccurrences(
                of: parentSuffixPattern,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            let classId = intValue(item["class_id"]) ?? 0
            let className = (item["class_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let year = (item["year"] as? String) ?? intValue(item["year"]).map(String.init) ?? ""
            let semester = (item["semester"] as? String) ?? intValue(item["semester"]).map(String.init) ?? ""
            let term = (!year.isEmpty && !semester.isEmpty) ? "\(year)-\(semester)" : ""

            let key = "\(courseCode)|\(classId)"
            if let existing = grouped[key] {
                grouped[key] = EdunexCourse(
                    courseId: existing.courseId,
                    relatedCourseIds: existing.relatedCourseIds + [courseId],
                    courseCode: existing.courseCode,
                    courseName: existing.courseName,
                    classId: existing.classId,
                    className: existing.className,
                    term: existing.term
                )
            } else {
                grouped[key] = EdunexCourse(
                    courseId: courseId,
                    relatedCourseIds: [],
                    courseCode: courseCode,
                    courseName: cleanName.isEmpty ? courseCode : cleanName,
                    classId: classId,
                    className: className,
                    term: term
                )
            }
        }

        return grouped.values.sorted { $0.courseCode < $1.courseCode }
    }

    public static func parseTasks(
        _ data: Data,
        courseId: Int,
        courseCode: String,
        courseName: String,
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback
    ) throws -> [AcademicDeadline] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else {
            throw EdunexClientError.decodingError("Invalid /course/tasks envelope.")
        }

        var deadlines: [AcademicDeadline] = []
        for item in items {
            guard let id = intValue(item["id"]),
                  let attrs = item["attributes"] as? [String: Any],
                  let title = (attrs["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let dueDate = parseEdunexTimestamp(attrs["end_at"] as? String) else {
                continue
            }

            let showScore = boolValue(attrs["show_score"]) ?? false
            let answers = (attrs["answers"] as? [[String: Any]]) ?? []
            let status = resolveSubmissionStatus(from: answers, showScore: showScore)
            let resolvedCourseId = intValue(attrs["course_id"]) ?? courseId
            let resolvedCourseName = ((attrs["course_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? courseName

            deadlines.append(
                AcademicDeadline(
                    id: "itb-edunex-task-\(id)",
                    campus: campus,
                    courseCode: courseCode,
                    courseName: resolvedCourseName,
                    title: title,
                    dueDate: dueDate,
                    submissionStatus: status,
                    sourceURL: URL(string: "https://edunex.itb.ac.id/course/\(resolvedCourseId)")
                )
            )
        }
        return deadlines
    }

    public static func parseExams(
        _ data: Data,
        courseId: Int,
        courseCode: String,
        courseName: String,
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback
    ) throws -> [AcademicDeadline] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else {
            throw EdunexClientError.decodingError("Invalid /exam/exams envelope.")
        }

        var exams: [AcademicDeadline] = []
        for item in items {
            guard let id = intValue(item["id"]) else { continue }
            let attrs = (item["attributes"] as? [String: Any]) ?? item
            let title = ((attrs["name"] as? String) ?? (attrs["title"] as? String) ?? "Ujian \(courseCode)")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let dueDate = parseEdunexTimestamp(attrs["end_at"] as? String)
                ?? parseEdunexTimestamp(attrs["start_at"] as? String) else {
                continue
            }

            exams.append(
                AcademicDeadline(
                    id: "itb-edunex-exam-\(id)",
                    campus: campus,
                    courseCode: courseCode,
                    courseName: courseName,
                    title: title,
                    dueDate: dueDate,
                    submissionStatus: .notSubmitted,
                    sourceURL: URL(string: "https://edunex.itb.ac.id/course/\(courseId)")
                )
            )
        }
        return exams
    }

    /// Parses Edunex timestamps: ISO-8601 with explicit offset (`2026-09-17T12:00:00+07:00`)
    /// and naive WIB wall-clock strings (`2026-09-16 16:15:33` -> interpreted as `+07:00`).
    public static func parseEdunexTimestamp(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let pattern = #"^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}(?::\d{2})?)(?:\.\d+)?(Z|[+-]\d{2}:?\d{2})?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = trimmed as NSString
        guard let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }

        let day = ns.substring(with: match.range(at: 1))
        var time = ns.substring(with: match.range(at: 2))
        if time.count == 5 {
            time += ":00"
        }

        let zone: String
        if match.range(at: 3).location != NSNotFound {
            let rawZone = ns.substring(with: match.range(at: 3)).uppercased()
            if rawZone.count == 5 && (rawZone.hasPrefix("+") || rawZone.hasPrefix("-")) {
                zone = "\(rawZone.prefix(3)):\(rawZone.suffix(2))"
            } else {
                zone = rawZone
            }
        } else {
            // Naive Edunex timestamps are WIB (UTC+7)
            zone = "+07:00"
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: "\(day)T\(time)\(zone)")
    }

    private static func resolveSubmissionStatus(from answers: [[String: Any]], showScore: Bool) -> AcademicSubmissionStatus {
        guard !answers.isEmpty else { return .notSubmitted }

        // Per API.md: handed-in answer wins; otherwise latest draft by updated_at.
        let chosen: [String: Any]
        if let sent = answers.first(where: { boolValue($0["is_sent"]) == true }) {
            chosen = sent
        } else {
            chosen = answers.sorted { lhs, rhs in
                let lTime = parseEdunexTimestamp(lhs["updated_at"] as? String)?.timeIntervalSince1970 ?? 0
                let rTime = parseEdunexTimestamp(rhs["updated_at"] as? String)?.timeIntervalSince1970 ?? 0
                return lTime > rTime
            }.first ?? answers[0]
        }

        let isSent = boolValue(chosen["is_sent"]) ?? false
        let verifiedAt = parseEdunexTimestamp(chosen["verified_at"] as? String)
        let score = doubleValue(chosen["score"])

        if isSent {
            if verifiedAt != nil || (showScore && score != nil && score != 0) {
                return .graded
            }
            return .submitted
        }

        // Unsent answer (either saved draft or handed back with verified_at) -> .draft
        return .draft
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func boolValue(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.intValue == 1 }
        if let s = any as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true": return true
            case "0", "false": return false
            default: return nil
            }
        }
        return nil
    }
}

// MARK: - Edunex ITB LMS Provider

private struct EdunexStoredCredentials: Codable, Sendable {
    let accessToken: String
    let accountLabel: String
    let fullName: String
    let nim: String
}

@MainActor
@Observable
public final class EdunexITBProvider: LMSProvider {
    public static let ssoLoginURL = URL(string: "https://sso-edunex.itb.ac.id/")!
    public static let keychainService = "com.lumilite.lms.itb.edunex"
    public static let keychainAccount = "access_token"
    public static let cacheSourceID = "edunex"

    public let campus: CampusProfile
    public let campusID: String = "itb"
    public var providerName: String { "Edunex ITB" }

    public private(set) var connectionState: CampusConnectionState = .disconnected
    public private(set) var deadlines: [AcademicDeadline] = []
    public private(set) var accountFullName: String? = nil
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil

    private let client: EdunexRESTClient
    private let syncEngine: any EphemeralWebSyncRunning
    private let credentialStore: any ScheduleCredentialStore
    private let cache: ITBLMSOfflineCache

    private let credentialRestore: CampusCredentialRestore
    /// Background Keychain read started by `init` (`.background` only); tests await it.
    public private(set) var credentialRestoreTask: Task<Void, Never>?
    public func waitForCredentialRestore() async { await credentialRestoreTask?.value }

    public init(
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback,
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        credentialStore: any ScheduleCredentialStore = KeychainScheduleCredentialStore(),
        cache: ITBLMSOfflineCache = ITBLMSOfflineCache(),
        transport: any URLDataTransport = URLSession.shared,
        credentialRestore: CampusCredentialRestore = .immediate
    ) {
        self.credentialRestore = credentialRestore
        self.campus = campus
        self.client = EdunexRESTClient(campus: campus, transport: transport)
        self.syncEngine = syncEngine ?? EphemeralWebSyncEngine()
        self.credentialStore = credentialStore
        self.cache = cache
        restoreOfflineState()
    }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    public static func makeSignInRequest() -> EphemeralWebSyncRequest {
        let storageScript = EphemeralWebSyncEngine.localStorageReaderScript(
            key: "auth",
            targetHostSuffix: "edunex.itb.ac.id"
        )
        return EphemeralWebSyncRequest(
            title: "Sign in to Edunex ITB (Microsoft INA)",
            startURL: ssoLoginURL,
            allowedHosts: [
                "sso-edunex.itb.ac.id",
                "edunex.itb.ac.id",
                "login.microsoftonline.com",
                "login.microsoft.com",
                "login.live.com",
                "account.live.com",
                "sso.itb.ac.id",
                "sts.itb.ac.id"
            ],
            userScripts: [
                EphemeralUserScript(source: storageScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            ],
            localStorageKey: "auth",
            completionHostSuffixes: ["edunex.itb.ac.id"],
            timeout: 300
        )
    }

    // MARK: - LMSProvider

    public func connect() async throws {
        isSyncing = true
        connectionState = .connecting
        lastError = nil
        defer { isSyncing = false }

        do {
            let result = try await syncEngine.run(request: Self.makeSignInRequest())
            guard let authRaw = result.localStorageValue else {
                throw EdunexClientError.missingAccessToken
            }
            let token = try EdunexRESTClient.extractAccessToken(fromLocalStorageAuthJSON: authRaw)
            try await validateAndPersist(token: token)
        } catch {
            lastError = error.localizedDescription
            connectionState = .error(error.localizedDescription)
            throw error
        }
    }

    public func connectWithAccessToken(_ rawToken: String) async throws {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard EdunexRESTClient.isLikelyJWT(token) else {
            let err = EdunexClientError.invalidAccessToken
            lastError = err.localizedDescription
            connectionState = .error(err.localizedDescription)
            throw err
        }

        isSyncing = true
        connectionState = .connecting
        lastError = nil
        defer { isSyncing = false }

        do {
            try await validateAndPersist(token: token)
        } catch {
            lastError = error.localizedDescription
            connectionState = .error(error.localizedDescription)
            throw error
        }
    }

    public func disconnect() async {
        syncEngine.cancel()
        try? credentialStore.delete(service: Self.keychainService, account: Self.keychainAccount)
        cache.clear(for: Self.cacheSourceID)
        deadlines = []
        accountFullName = nil
        lastSyncedAt = nil
        lastError = nil
        connectionState = .disconnected
    }

    public func fetchDeadlines() async throws -> [AcademicDeadline] {
        let store = credentialStore
        let service = Self.keychainService
        let account = Self.keychainAccount
        guard let data = await CampusKeychainRead.offMain({ try? store.load(service: service, account: account) }),
              let stored = try? JSONDecoder().decode(EdunexStoredCredentials.self, from: data) else {
            connectionState = .disconnected
            return []
        }

        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        do {
            let me = try await client.fetchMe(token: stored.accessToken)
            let fetched = try await client.fetchAllDeadlines(token: stored.accessToken)
            let now = Date()
            let label = me.nim.isEmpty ? me.name : me.nim

            deadlines = fetched
            accountFullName = me.name
            lastSyncedAt = now
            connectionState = .connected(accountLabel: label)
            cache.save(
                ITBLMSCachePayload(
                    sourceID: Self.cacheSourceID,
                    accountLabel: label,
                    fullName: me.name,
                    deadlines: fetched,
                    syncedAt: now
                )
            )
            return fetched
        } catch let error as EdunexClientError {
            lastError = error.localizedDescription
            if case .unauthorized = error {
                try? credentialStore.delete(service: Self.keychainService, account: Self.keychainAccount)
                connectionState = .error(error.localizedDescription)
            }
            throw error
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    // MARK: - Internal Helpers

    private func validateAndPersist(token: String) async throws {
        let me = try await client.fetchMe(token: token)
        let label = me.nim.isEmpty ? me.name : me.nim
        let creds = EdunexStoredCredentials(
            accessToken: token,
            accountLabel: label,
            fullName: me.name,
            nim: me.nim
        )
        if let encoded = try? JSONEncoder().encode(creds) {
            try credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
        }
        accountFullName = me.name
        connectionState = .connected(accountLabel: label)
        _ = try await fetchDeadlines()
    }

    private func restoreOfflineState() {
        if let cached = cache.load(for: Self.cacheSourceID) {
            deadlines = cached.deadlines
            lastSyncedAt = cached.syncedAt
            accountFullName = cached.fullName
        }
        connectionState = .disconnected

        let store = credentialStore
        let service = Self.keychainService
        let account = Self.keychainAccount
        let read: @Sendable () -> Data? = { try? store.load(service: service, account: account) }
        let apply: (Data?) -> Void = { [weak self] data in
            guard let self, let data,
                  let stored = try? JSONDecoder().decode(EdunexStoredCredentials.self, from: data),
                  !stored.accessToken.isEmpty else { return }
            self.accountFullName = stored.fullName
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
