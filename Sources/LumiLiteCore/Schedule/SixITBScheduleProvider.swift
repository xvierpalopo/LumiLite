import Foundation
import Observation

public enum SixScheduleError: LocalizedError, Equatable, Sendable {
    case missingSessionCookie
    case unauthorized
    case notStudentAccount
    case actionNeededPengkinianDataInduk
    case rateLimited(retryAfterSeconds: Int?)
    case networkError(String)
    case parseError(String)

    public var errorDescription: String? {
        switch self {
        case .missingSessionCookie:
            return "SIX session cookie (khongguan) was not found after sign-in."
        case .unauthorized:
            return "SIX ITB session has expired. Please sign in again."
        case .notStudentAccount:
            return "SIX signed in a non-student account. Only student schedules are supported."
        case .actionNeededPengkinianDataInduk:
            return "SIX requires Pengkinian Data Induk on six.itb.ac.id before reading your schedule."
        case .rateLimited(let seconds):
            if let seconds {
                return "SIX rate limit reached (HTTP 429). Retry after \(seconds)s."
            }
            return "SIX rate limit reached (HTTP 429). Please try again later."
        case .networkError(let detail):
            return "SIX network error: \(detail)"
        case .parseError(let detail):
            return "Unable to parse SIX HTML: \(detail)"
        }
    }
}

public struct SixStatusMetadata: Equatable, Sendable {
    public let nim: String
    public let studentId: String
    public let term: String
    public let studentName: String

    public init(nim: String, studentId: String, term: String, studentName: String) {
        self.nim = nim
        self.studentId = studentId
        self.term = term
        self.studentName = studentName
    }
}

private struct SixStoredSession: Codable, Sendable {
    let khongguanCookie: String
    let nim: String?
    let accountLabel: String
    let savedAt: Date
}

/// Blocks 3xx redirects to private SIX paths (`datainduk`, `controlpanel`, `ktm`, `pddikti`)
/// or login endpoints before any response body is downloaded.
public final class SixRedirectBlockerDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public override init() {
        super.init()
    }

    public static func shouldBlockRedirect(to url: URL?) -> Bool {
        guard let url else { return false }
        let path = url.path.lowercased()
        let abs = url.absoluteString.lowercased()
        if SixITBScheduleProvider.isPrivateBlockedPath(path) || SixITBScheduleProvider.isPrivateBlockedPath(abs) {
            return true
        }
        if path.contains("/login") || (url.host?.lowercased().contains("login.microsoftonline.com") == true) {
            return true
        }
        return false
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if Self.shouldBlockRedirect(to: request.url) {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Institut Teknologi Bandung SIX read-only schedule provider (Phase 2B).
/// Strictly read-only `GET` requests: never marks attendance ("Tandai Hadir"),
/// never touches KRS/DRS/URS, and refuses private redirects (`datainduk`, `controlpanel`, `ktm`, `pddikti`).
@MainActor
@Observable
public final class SixITBScheduleProvider: ScheduleProvider, CampusIdentifiable {
    public static let baseURL = URL(string: "https://six.itb.ac.id")!
    public static let loginMS365URL = URL(string: "https://six.itb.ac.id/login/MS365")!
    public static let keychainService = "com.lumilite.schedule.itb.six"
    public static let keychainAccount = "khongguan_session"
    public nonisolated static let privateBlockedPathTokens = ["datainduk", "controlpanel", "ktm", "pddikti"]

    /// Ephemeral `URLSession` with `SixRedirectBlockerDelegate` so 3xx redirects to private
    /// SIX pages are halted before download and cookies are never persisted in `HTTPCookieStorage.shared`.
    public nonisolated static let defaultTransport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: SixRedirectBlockerDelegate(), delegateQueue: nil)
    }()

    public let campus: CampusProfile
    public let campusID: String = "itb"
    public var providerName: String { "SIX ITB" }

    public private(set) var connectionState: CampusConnectionState = .disconnected
    public private(set) var cachedSessions: [ClassSession] = []
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil

    private let syncEngine: any EphemeralWebSyncRunning
    private let credentialStore: any ScheduleCredentialStore
    private let cache: ScheduleOfflineCache
    private let transport: any URLDataTransport
    private let referenceDateProvider: @Sendable () -> Date
    private let politeDelayNanoseconds: UInt64
    private let rateLimitBaseBackoffNanoseconds: UInt64

    private let credentialRestore: CampusCredentialRestore
    /// Background Keychain read started by `init` (`.background` only); tests await it.
    public private(set) var credentialRestoreTask: Task<Void, Never>?
    public func waitForCredentialRestore() async { await credentialRestoreTask?.value }

    public init(
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback,
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        credentialStore: any ScheduleCredentialStore = KeychainScheduleCredentialStore(),
        cache: ScheduleOfflineCache = ScheduleOfflineCache(),
        transport: any URLDataTransport = SixITBScheduleProvider.defaultTransport,
        referenceDateProvider: @escaping @Sendable () -> Date = { Date() },
        credentialRestore: CampusCredentialRestore = .immediate,
        politeDelayNanoseconds: UInt64 = 350_000_000,
        rateLimitBaseBackoffNanoseconds: UInt64 = 1_000_000_000
    ) {
        self.credentialRestore = credentialRestore
        self.campus = campus
        self.syncEngine = syncEngine ?? EphemeralWebSyncEngine()
        self.credentialStore = credentialStore
        self.cache = cache
        self.transport = transport
        self.referenceDateProvider = referenceDateProvider
        self.politeDelayNanoseconds = politeDelayNanoseconds
        self.rateLimitBaseBackoffNanoseconds = rateLimitBaseBackoffNanoseconds
        restoreOfflineState()
    }

    public static func makeSignInRequest() -> EphemeralWebSyncRequest {
        EphemeralWebSyncRequest(
            title: "Sign in to SIX ITB (MS365 / INA)",
            startURL: loginMS365URL,
            allowedHosts: [
                "six.itb.ac.id",
                "login.microsoftonline.com",
                "login.microsoft.com",
                "login.live.com",
                "account.live.com",
                "sso.itb.ac.id",
                "sts.itb.ac.id"
            ],
            cookiesTargetURL: baseURL,
            cookieNamesToCapture: ["khongguan"],
            completionHostSuffixes: ["six.itb.ac.id"],
            timeout: 300
        )
    }

    // MARK: - ScheduleProvider

    public func connect() async throws {
        isSyncing = true
        connectionState = .connecting
        lastError = nil
        defer { isSyncing = false }

        do {
            let result = try await syncEngine.run(request: Self.makeSignInRequest())
            guard let cookie = result.cookies.first(where: { $0.name == "khongguan" && Self.isValidCookieValue($0.value) }) else {
                throw SixScheduleError.missingSessionCookie
            }

            let stored = SixStoredSession(
                khongguanCookie: cookie.value,
                nim: nil,
                accountLabel: "SIX ITB",
                savedAt: referenceDateProvider()
            )
            if let encoded = try? JSONEncoder().encode(stored) {
                try credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
            }

            _ = try await fetchScheduleWithCookie(cookie.value)
        } catch {
            lastError = error.localizedDescription
            connectionState = .error(error.localizedDescription)
            throw error
        }
    }

    public func applyCapturedSessionCookie(_ cookieValue: String) async throws -> [ClassSession] {
        guard Self.isValidCookieValue(cookieValue) else {
            throw SixScheduleError.missingSessionCookie
        }
        isSyncing = true
        connectionState = .connecting
        lastError = nil
        defer { isSyncing = false }

        do {
            let stored = SixStoredSession(
                khongguanCookie: cookieValue,
                nim: nil,
                accountLabel: "SIX ITB",
                savedAt: referenceDateProvider()
            )
            if let encoded = try? JSONEncoder().encode(stored) {
                try credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
            }
            return try await fetchScheduleWithCookie(cookieValue)
        } catch {
            lastError = error.localizedDescription
            connectionState = .error(error.localizedDescription)
            throw error
        }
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
        let store = credentialStore
        let service = Self.keychainService
        let account = Self.keychainAccount
        guard let data = await CampusKeychainRead.offMain({ try? store.load(service: service, account: account) }),
              let stored = try? JSONDecoder().decode(SixStoredSession.self, from: data),
              Self.isValidCookieValue(stored.khongguanCookie) else {
            try await connect()
            return cachedSessions
        }

        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        do {
            return try await fetchScheduleWithCookie(stored.khongguanCookie)
        } catch {
            lastError = error.localizedDescription
            if case SixScheduleError.unauthorized = error {
                connectionState = .error(error.localizedDescription)
            }
            throw error
        }
    }

    // MARK: - Read-Only Fetch Pipeline

    private func fetchScheduleWithCookie(_ cookieValue: String) async throws -> [ClassSession] {
        // 1. GET /home -> NIM
        let homeHTML = try await performReadOnlyGET(path: "/home", cookieValue: cookieValue)
        let nim = try Self.parseNIM(from: homeHTML)

        if politeDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: politeDelayNanoseconds)
        }

        // 2. GET /app/mahasiswa:{nim}/statusmhs -> studentId, term, name
        let statusHTML = try await performReadOnlyGET(path: "/app/mahasiswa:\(nim)/statusmhs", cookieValue: cookieValue)
        let meta = try Self.parseStatusMetadata(from: statusHTML, nim: nim)

        if politeDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: politeDelayNanoseconds)
        }

        // 3. GET /app/mahasiswa:{nim}+{term}/kelas/jadwal/mahasiswa/{sid}?bulan={YYYYMM}
        let monthParam = Self.wibMonthString(from: referenceDateProvider())
        let timetablePath = "/app/mahasiswa:\(nim)+\(meta.term)/kelas/jadwal/mahasiswa/\(meta.studentId)?bulan=\(monthParam)"
        let timetableHTML = try await performReadOnlyGET(path: timetablePath, cookieValue: cookieValue)

        let sessions = try Self.parseTimetableHTML(timetableHTML, campus: campus)
        let now = referenceDateProvider()
        let label = meta.studentName.isEmpty ? nim : "\(meta.studentName) (\(nim))"

        if let encoded = try? JSONEncoder().encode(
            SixStoredSession(khongguanCookie: cookieValue, nim: nim, accountLabel: label, savedAt: now)
        ) {
            try? credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
        }

        cachedSessions = sessions
        lastSyncedAt = now
        connectionState = .connected(accountLabel: label)
        cache.save(
            ScheduleCachePayload(
                campusID: campusID,
                providerName: providerName,
                accountLabel: label,
                sessions: sessions,
                syncedAt: now
            )
        )
        return sessions
    }

    private func performReadOnlyGET(path: String, cookieValue: String) async throws -> String {
        guard let url = URL(string: path, relativeTo: Self.baseURL)?.absoluteURL else {
            throw SixScheduleError.networkError("Invalid SIX URL path: \(path)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.httpShouldHandleCookies = false
        request.setValue("khongguan=\(cookieValue)", forHTTPHeaderField: "Cookie")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue("id-ID,id;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        let maxAttempts = 3
        for attempt in 0..<maxAttempts {
            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await transport.data(for: request)
            } catch {
                throw SixScheduleError.networkError(error.localizedDescription)
            }

            if let http = response as? HTTPURLResponse {
                if let finalPath = http.url?.path.lowercased(),
                   Self.isPrivateBlockedPath(finalPath) {
                    throw SixScheduleError.actionNeededPengkinianDataInduk
                }
                if let location = http.value(forHTTPHeaderField: "Location")?.lowercased() {
                    if Self.isPrivateBlockedPath(location) {
                        throw SixScheduleError.actionNeededPengkinianDataInduk
                    }
                    if location.contains("/login") || location.contains("login.microsoftonline.com") {
                        throw SixScheduleError.unauthorized
                    }
                }
                if http.statusCode == 401 {
                    throw SixScheduleError.unauthorized
                }
                if http.statusCode == 429 {
                    let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
                    if attempt + 1 < maxAttempts {
                        let multiplier = UInt64(1 << attempt)
                        let delayNs: UInt64
                        if rateLimitBaseBackoffNanoseconds == 0 {
                            delayNs = 0
                        } else if let retry, retry > 0 {
                            delayNs = UInt64(min(retry, 15)) * rateLimitBaseBackoffNanoseconds
                        } else {
                            delayNs = multiplier * rateLimitBaseBackoffNanoseconds
                        }
                        if delayNs > 0 {
                            try? await Task.sleep(nanoseconds: delayNs)
                        }
                        continue
                    }
                    throw SixScheduleError.rateLimited(retryAfterSeconds: retry)
                }
                if !(200...299).contains(http.statusCode) {
                    throw SixScheduleError.networkError("SIX returned HTTP \(http.statusCode).")
                }
            }

            let html = String(data: data, encoding: .utf8) ?? ""
            if html.contains("/login") && !html.contains("/logout") {
                throw SixScheduleError.unauthorized
            }
            return html
        }

        throw SixScheduleError.rateLimited(retryAfterSeconds: nil)
    }

    // MARK: - Pure Validation & HTML Parsers (Unit-Testable)

    public static func isValidCookieValue(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return value.range(of: #"^[\w%+/=.-]+$"#, options: .regularExpression) != nil
    }

    public nonisolated static func isPrivateBlockedPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return privateBlockedPathTokens.contains { lower.contains($0) }
    }

    public static func wibMonthString(from date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 7 * 3600) ?? .current
        let comps = cal.dateComponents([.year, .month], from: date)
        return String(format: "%04d%02d", comps.year ?? 2026, comps.month ?? 1)
    }

    /// Extracts the student NIM from SIX `/home` HTML and rejects lecturer (`/app/dosen:`) accounts.
    public static func parseNIM(from homeHTML: String) throws -> String {
        let pattern = #"(?:\/app\/|[?&]context=)mahasiswa:(\d+)"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
            let ns = homeHTML as NSString
            if let match = regex.firstMatch(in: homeHTML, range: NSRange(location: 0, length: ns.length)) {
                return ns.substring(with: match.range(at: 1))
            }
        }
        if homeHTML.range(of: #"(?:\/app\/|[?&]context=)dosen:"#, options: [.regularExpression, .caseInsensitive]) != nil {
            throw SixScheduleError.notStudentAccount
        }
        throw SixScheduleError.parseError("Student NIM link was not found on SIX /home.")
    }

    /// Extracts SIX internal student ID (`sid`), active term (`YYYY-1`/`2`/`3`), and student name from `/statusmhs`.
    public static func parseStatusMetadata(from statusHTML: String, nim: String) throws -> SixStatusMetadata {
        let sidPatterns = [
            #"\/kelas\/jadwal\/mahasiswa\/(\d+)"#,
            #"\/transkrip\/(?:historis|kurikulum)\/(\d+)"#,
            #"[?&]mahasiswa_id=(\d+)"#
        ]
        var foundStudentId: String? = nil
        let ns = statusHTML as NSString
        for pattern in sidPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: statusHTML, range: NSRange(location: 0, length: ns.length)) {
                foundStudentId = ns.substring(with: match.range(at: 1))
                break
            }
        }
        guard let studentId = foundStudentId else {
            throw SixScheduleError.parseError("SIX internal student ID was not found on /statusmhs.")
        }

        // Term format: "Semester 1-2026/2027" -> "2026-1"
        guard let termRegex = try? NSRegularExpression(pattern: #"\b([123])\s*-\s*(\d{4})\s*\/\s*(\d{4})\b"#),
              let termMatch = termRegex.firstMatch(in: statusHTML, range: NSRange(location: 0, length: ns.length)) else {
            throw SixScheduleError.parseError("Active semester term was not found on /statusmhs.")
        }
        let half = ns.substring(with: termMatch.range(at: 1))
        let year = ns.substring(with: termMatch.range(at: 2))
        let term = "\(year)-\(half)"

        var studentName = ""
        if let nameRegex = try? NSRegularExpression(
            pattern: #"<a\b[^>]*class="[^"]*dropdown-toggle[^"]*"[^>]*>[\s\S]*?fa-user-circle-o[\s\S]*?<\/i>([\s\S]*?)<\/a>"#,
            options: [.caseInsensitive]
        ), let nameMatch = nameRegex.firstMatch(in: statusHTML, range: NSRange(location: 0, length: ns.length)) {
            studentName = CampusIDResolver.stripHTMLTags(ns.substring(with: nameMatch.range(at: 1)))
        }

        return SixStatusMetadata(nim: nim, studentId: studentId, term: term, studentName: studentName)
    }

    /// Parses SIX's Monday-first monthly HTML timetable grid (`/kelas/jadwal/mahasiswa/{sid}?bulan=YYYYMM`)
    /// into deduplicated weekly `[ClassSession]` items (handling both linked `a[data-url*='/pertemuan/']`
    /// meetings and greyed-out `span.text-muted` cross-program meetings).
    public static func parseTimetableHTML(
        _ html: String,
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback
    ) throws -> [ClassSession] {
        guard let trRegex = try? NSRegularExpression(pattern: #"<tr\b[^>]*>([\s\S]*?)<\/tr>"#, options: [.caseInsensitive]),
              let tdRegex = try? NSRegularExpression(pattern: #"<td\b[^>]*>([\s\S]*?)<\/td>"#, options: [.caseInsensitive]),
              let linkedRegex = try? NSRegularExpression(
                  pattern: #"<div\b[^>]*title="([^"]*)"[^>]*>[\s\S]*?<a\b[^>]*data-url="[^"]*\/pertemuan\/(\d+)[^"]*"[^>]*data-kuliah="([^"]*)"[^>]*>([\s\S]*?)<\/a>[\s\S]*?<\/div>"#,
                  options: [.caseInsensitive]
              ),
              let plainRegex = try? NSRegularExpression(
                  pattern: #"<div\b[^>]*title="([^"]*)"[^>]*>\s*<span\b[^>]*class="[^"]*text-muted[^"]*"[^>]*>([\s\S]*?)<\/span>\s*<\/div>"#,
                  options: [.caseInsensitive]
              ),
              let timeRegex = try? NSRegularExpression(pattern: #"(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})"#),
              let codeRegex = try? NSRegularExpression(pattern: #"\b([A-Z]{2}\d{4})\b"#) else {
            throw SixScheduleError.parseError("Failed to compile SIX timetable regular expressions.")
        }

        var deduplicated: [String: ClassSession] = [:]
        let nsHTML = html as NSString
        let trMatches = trRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        for trMatch in trMatches {
            let trInner = nsHTML.substring(with: trMatch.range(at: 1))
            let nsTr = trInner as NSString
            let tdMatches = tdRegex.matches(in: trInner, range: NSRange(location: 0, length: nsTr.length))
            guard tdMatches.count >= 5 else { continue }

            for (columnIndex, tdMatch) in tdMatches.enumerated() {
                // SIX timetable grid is Monday-first (column 0 = Mon .. 5 = Sat, 6 = Sun)
                // Foundation Calendar weekday: 1 = Sun, 2 = Mon .. 7 = Sat
                let weekday = ((columnIndex + 1) % 7) + 1
                let tdHTML = nsTr.substring(with: tdMatch.range(at: 1))
                let nsTd = tdHTML as NSString

                // 1. Linked meetings (`a[data-url*='/pertemuan/']`)
                for m in linkedRegex.matches(in: tdHTML, range: NSRange(location: 0, length: nsTd.length)) {
                    let divTitle = CampusIDResolver.decodeHTMLText(nsTd.substring(with: m.range(at: 1)))
                    let dataKuliah = CampusIDResolver.decodeHTMLText(nsTd.substring(with: m.range(at: 3)))
                    let linkText = CampusIDResolver.stripHTMLTags(nsTd.substring(with: m.range(at: 4)))

                    guard let (courseCode, courseName) = splitCourseCodeAndName(dataKuliah, codeRegex: codeRegex),
                          let (sh, sm, eh, em) = extractTimeRange(from: linkText, regex: timeRegex) else {
                        continue
                    }

                    let activity = extractTrailingParen(from: divTitle) ?? "Kuliah"
                    let room = extractRoom(from: linkText, activity: activity) ?? ""
                    let key = "\(weekday)|\(sh):\(sm)-\(eh):\(em)|\(courseCode)"
                    if deduplicated[key] == nil {
                        deduplicated[key] = ClassSession(
                            id: "itb-six-\(weekday)-\(sh)\(sm)-\(courseCode)",
                            campus: campus,
                            courseCode: courseCode,
                            courseName: courseName,
                            weekday: weekday,
                            startHour: sh,
                            startMinute: sm,
                            endHour: eh,
                            endMinute: em,
                            location: room,
                            lecturer: ""
                        )
                    }
                }

                // 2. Greyed-out cross-program meetings (`div[title] > span.text-muted`)
                for m in plainRegex.matches(in: tdHTML, range: NSRange(location: 0, length: nsTd.length)) {
                    let divTitle = CampusIDResolver.decodeHTMLText(nsTd.substring(with: m.range(at: 1)))
                    let spanHTML = nsTd.substring(with: m.range(at: 2))
                    let spanText = CampusIDResolver.stripHTMLTags(spanHTML)

                    let nsSpan = spanText as NSString
                    guard let codeMatch = codeRegex.firstMatch(in: spanText, range: NSRange(location: 0, length: nsSpan.length)),
                          let (sh, sm, eh, em) = extractTimeRange(from: spanText, regex: timeRegex) else {
                        continue
                    }

                    let courseCode = nsSpan.substring(with: codeMatch.range(at: 1))
                    let activity = extractTrailingParen(from: divTitle) ?? "Kuliah"
                    let courseName = divTitle
                        .replacingOccurrences(of: "(\(activity))", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let room = extractRoom(from: spanText, activity: activity) ?? ""
                    let key = "\(weekday)|\(sh):\(sm)-\(eh):\(em)|\(courseCode)"

                    if deduplicated[key] == nil {
                        deduplicated[key] = ClassSession(
                            id: "itb-six-nolink-\(weekday)-\(sh)\(sm)-\(courseCode)",
                            campus: campus,
                            courseCode: courseCode,
                            courseName: courseName.isEmpty ? courseCode : courseName,
                            weekday: weekday,
                            startHour: sh,
                            startMinute: sm,
                            endHour: eh,
                            endMinute: em,
                            location: room,
                            lecturer: ""
                        )
                    }
                }
            }
        }

        return deduplicated.values.sorted { lhs, rhs in
            if lhs.weekday != rhs.weekday { return lhs.weekday < rhs.weekday }
            if lhs.startHour != rhs.startHour { return lhs.startHour < rhs.startHour }
            if lhs.startMinute != rhs.startMinute { return lhs.startMinute < rhs.startMinute }
            return lhs.courseCode < rhs.courseCode
        }
    }

    private static func splitCourseCodeAndName(_ dataKuliah: String, codeRegex: NSRegularExpression) -> (String, String)? {
        let ns = dataKuliah as NSString
        guard let match = codeRegex.firstMatch(in: dataKuliah, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let code = ns.substring(with: match.range(at: 1))
        let name = dataKuliah
            .replacingOccurrences(of: code, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (code, name.isEmpty ? code : name)
    }

    private static func extractTimeRange(from text: String, regex: NSRegularExpression) -> (Int, Int, Int, Int)? {
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let sh = Int(ns.substring(with: match.range(at: 1))),
              let sm = Int(ns.substring(with: match.range(at: 2))),
              let eh = Int(ns.substring(with: match.range(at: 3))),
              let em = Int(ns.substring(with: match.range(at: 4))),
              (0...23).contains(sh), (0...59).contains(sm), (0...23).contains(eh), (0...59).contains(em) else {
            return nil
        }
        return (sh, sm, eh, em)
    }

    private static func extractTrailingParen(from text: String) -> String? {
        guard let open = text.lastIndex(of: "("),
              let close = text.lastIndex(of: ")"),
              open < close else {
            return nil
        }
        let content = text[text.index(after: open)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
        return content.isEmpty ? nil : content
    }

    private static func extractRoom(from text: String, activity: String) -> String? {
        let marker = "(\(activity)"
        guard let markerRange = text.range(of: marker, options: [.backwards, .caseInsensitive]) else {
            return nil
        }
        let tail = text[markerRange.upperBound...]
        guard let closeIdx = tail.firstIndex(of: ")") else { return nil }
        let room = tail[..<closeIdx].trimmingCharacters(in: .whitespacesAndNewlines)
        return room.isEmpty ? nil : room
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
            guard let self, let data, let stored = try? JSONDecoder().decode(SixStoredSession.self, from: data) else { return }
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
