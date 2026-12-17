import AppKit
import Foundation
import Observation

// MARK: - EMAS 3 Auth Mode & Offline Cache (Non-Secret)

public enum Emas3AuthMode: String, Codable, Equatable, Sendable {
    case restToken
    case ephemeralWebView
}

public struct Emas3CachePayload: Codable, Equatable, Sendable {
    public let sourceID: String
    public let accountLabel: String
    public let fullName: String?
    public let authMode: Emas3AuthMode
    public let deadlines: [AcademicDeadline]
    public let syncedAt: Date

    public init(
        sourceID: String = Emas3UIProvider.keychainNamespace,
        accountLabel: String,
        fullName: String? = nil,
        authMode: Emas3AuthMode = .restToken,
        deadlines: [AcademicDeadline],
        syncedAt: Date
    ) {
        self.sourceID = sourceID
        self.accountLabel = accountLabel
        self.fullName = fullName
        self.authMode = authMode
        self.deadlines = deadlines
        self.syncedAt = syncedAt
    }
}

/// Persists non-secret EMAS 3 deadlines in `~/Library/Application Support/LumiLite/lms-cache-ui-emas3.json`.
/// Never stores tokens, session cookies, or plaintext passwords.
public final class Emas3OfflineCache: Sendable {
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

    public var fileURL: URL {
        directoryURL.appendingPathComponent("lms-cache-ui-emas3.json")
    }

    public func save(_ payload: Emas3CachePayload) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: fileURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func load() -> Emas3CachePayload? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Emas3CachePayload.self, from: data)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

// MARK: - EMAS 3 UI LMS Provider (Moodle 4.x)

/// Moodle 4.x LMS adapter for EMAS 3 UI (`https://emas3.ui.ac.id`).
/// Reuses `MoodleRESTClient` with a strictly isolated Keychain namespace (`ui-emas3`)
/// and separate offline cache (`lms-cache-ui-emas3.json`) so SCELE tokens are never overwritten.
/// Supports credential login (`login/token.php`), manual Security Key paste (`user/managetoken.php`),
/// and an ephemeral `WKWebView` sync fallback for CAS SSO-only accounts.
@MainActor
@Observable
public final class Emas3UIProvider: LMSProvider {
    nonisolated public static let defaultBaseURL = URL(string: "https://emas3.ui.ac.id")!
    nonisolated public static let keychainNamespace = "ui-emas3"
    nonisolated public static let keychainService = "com.lumilite.lms.ui-emas3"
    nonisolated public static let keychainAccount = "moodle_token"
    nonisolated public static let deadlineIDPrefix = "emas3-"

    public let campus: CampusProfile = .ui
    public let baseURL: URL
    public var providerName: String { "EMAS 3" }
    public var securityKeyGuideURL: URL { baseURL.appendingPathComponent("user/managetoken.php") }

    public private(set) var connectionState: CampusConnectionState = .disconnected
    public private(set) var deadlines: [AcademicDeadline] = []
    public private(set) var accountFullName: String? = nil
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil
    public private(set) var lastErrorSuggestsSecurityKey: Bool = false
    public private(set) var lastErrorSuggestsWebSyncFallback: Bool = false
    public private(set) var activeAuthMode: Emas3AuthMode? = nil

    public var onDeadlinesUpdated: (([AcademicDeadline]) -> Void)?

    private let client: MoodleRESTClient
    private let credentialStore: any ScheduleCredentialStore
    private let cache: Emas3OfflineCache

    private let credentialRestore: CampusCredentialRestore
    /// Background Keychain read started by `init` (`.background` only); tests await it.
    public private(set) var credentialRestoreTask: Task<Void, Never>?
    public func waitForCredentialRestore() async { await credentialRestoreTask?.value }
    private let syncEngine: any EphemeralWebSyncRunning

    private var syncTimer: Timer?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var isBackgroundSyncRunning = false

    /// Power-saving periodic sync interval (45 minutes, REST token mode only).
    private let syncInterval: TimeInterval = 45 * 60
    private let minAutoSyncAge: TimeInterval = 15 * 60

    public init(
        baseURL: URL = defaultBaseURL,
        credentialStore: any ScheduleCredentialStore = KeychainScheduleCredentialStore(),
        cache: Emas3OfflineCache = Emas3OfflineCache(),
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        transport: any URLDataTransport = URLSession.shared,
        credentialRestore: CampusCredentialRestore = .immediate
    ) {
        self.credentialRestore = credentialRestore
        self.baseURL = baseURL
        self.credentialStore = credentialStore
        self.cache = cache
        self.syncEngine = syncEngine ?? EphemeralWebSyncEngine()
        self.client = MoodleRESTClient(baseURL: baseURL, campus: .ui, transport: transport)

        restoreOfflineState()
    }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    // MARK: - Ephemeral WebView Request Builder

    public static func makeWebSyncRequest(baseURL: URL = defaultBaseURL) -> EphemeralWebSyncRequest {
        var allowedHosts: Set<String> = [
            "emas3.ui.ac.id",
            "sso.ui.ac.id",
            "login.ui.ac.id",
            "accounts.ui.ac.id",
            "cas.ui.ac.id",
            "academic.ui.ac.id"
        ]
        if let customHost = baseURL.host?.lowercased(), !customHost.isEmpty {
            allowedHosts.insert(customHost)
        }

        let targetHost = baseURL.host?.lowercased() ?? "emas3.ui.ac.id"
        let ajaxInterceptor = EphemeralWebSyncEngine.fetchXHRInterceptorScript(
            urlPatterns: [
                #"lib\/ajax\/service\.php.*core_calendar_get_action_events"#,
                #"lib\/ajax\/service\.php"#
            ],
            allowedHosts: [targetHost]
        )
        let domReporter = EphemeralWebSyncEngine.domHTMLReporterScript(
            urlPathContains: "/my",
            allowedHosts: [targetHost]
        )

        return EphemeralWebSyncRequest(
            title: "Sign in to EMAS 3 UI (SSO UI)",
            startURL: baseURL.appendingPathComponent("my/"),
            allowedHosts: allowedHosts,
            userScripts: [
                EphemeralUserScript(source: ajaxInterceptor, injectionTime: .atDocumentStart, forMainFrameOnly: true),
                EphemeralUserScript(source: domReporter, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            ],
            cookiesTargetURL: baseURL,
            cookieNamesToCapture: ["MoodleSession"],
            completionHostSuffixes: [baseURL.host?.lowercased() ?? "emas3.ui.ac.id"],
            requiredPayloadKeys: ["service.php"],
            capturePageHTMLOnCompletion: true,
            timeout: 300
        )
    }

    // MARK: - LMSProvider Protocol

    public func connect() async throws {
        if let stored = await loadStoredCredentialsAsync(), !stored.token.isEmpty {
            try await validateAndPersist(token: stored.token)
            return
        }
        if activeAuthMode == .ephemeralWebView {
            try await connectWithWebSync()
            return
        }
        connectionState = .disconnected
    }

    /// Authenticates against EMAS 3 Moodle `login/token.php`.
    /// Plaintext passwords are used strictly in-memory for the token exchange and never persisted.
    public func connectWithCredentials(username: String, password: String) async throws {
        connectionState = .connecting
        isSyncing = true
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        lastErrorSuggestsWebSyncFallback = false
        defer { isSyncing = false }

        do {
            let token = try await client.authenticateWithCredentials(username: username, password: password)
            try await validateAndPersist(token: token)
        } catch let error as MoodleClientError {
            let message = Self.contextualizeErrorMessage(error.localizedDescription)
            lastError = message
            lastErrorSuggestsSecurityKey = error.suggestsSecurityKeyFallback
            lastErrorSuggestsWebSyncFallback = error.suggestsSecurityKeyFallback
            connectionState = .error(message)
            throw error
        } catch {
            let message = Self.contextualizeErrorMessage(error.localizedDescription)
            lastError = message
            connectionState = .error(message)
            throw error
        }
    }

    /// Connects using a manually pasted Moodle Security Key from `https://emas3.ui.ac.id/user/managetoken.php`.
    public func connectWithToken(_ rawToken: String) async throws {
        let cleaned = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            let err = MoodleClientError.invalidToken("Paste a valid EMAS 3 Security Key / Token.")
            lastError = err.localizedDescription
            connectionState = .error(err.localizedDescription)
            throw err
        }

        connectionState = .connecting
        isSyncing = true
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        lastErrorSuggestsWebSyncFallback = false
        defer { isSyncing = false }

        do {
            try await validateAndPersist(token: cleaned)
        } catch let error as MoodleClientError {
            let message = Self.contextualizeErrorMessage(error.localizedDescription)
            lastError = message
            lastErrorSuggestsSecurityKey = error.suggestsSecurityKeyFallback
            lastErrorSuggestsWebSyncFallback = error.suggestsSecurityKeyFallback
            connectionState = .error(message)
            throw error
        } catch {
            let message = Self.contextualizeErrorMessage(error.localizedDescription)
            lastError = message
            connectionState = .error(message)
            throw error
        }
    }

    /// Fallback sync path for CAS SSO-only UI accounts via an isolated, non-persistent `WKWebView`.
    public func connectWithWebSync() async throws {
        _ = try await syncViaEphemeralWebView()
    }

    @discardableResult
    public func syncViaEphemeralWebView(now: Date = Date()) async throws -> [AcademicDeadline] {
        connectionState = .connecting
        isSyncing = true
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        lastErrorSuggestsWebSyncFallback = false
        defer { isSyncing = false }

        do {
            let result = try await syncEngine.run(request: Self.makeWebSyncRequest(baseURL: baseURL))
            let parsed = try Self.parseWebSyncPayloads(result.interceptedPayloads, baseURL: baseURL, now: now)
            let displayName = Self.extractDisplayName(from: result.pageHTML)
            let label = displayName ?? "SSO UI (WebView)"

            deadlines = parsed
            accountFullName = displayName
            lastSyncedAt = now
            activeAuthMode = .ephemeralWebView
            connectionState = .connected(accountLabel: label)

            cache.save(
                Emas3CachePayload(
                    sourceID: Self.keychainNamespace,
                    accountLabel: label,
                    fullName: displayName,
                    authMode: .ephemeralWebView,
                    deadlines: parsed,
                    syncedAt: now
                )
            )
            onDeadlinesUpdated?(parsed)
            return parsed
        } catch {
            lastError = error.localizedDescription
            connectionState = .error(error.localizedDescription)
            throw error
        }
    }

    public func applyEphemeralSSOSync(
        deadlines parsed: [AcademicDeadline],
        accountLabel: String,
        fullName: String? = nil,
        syncedAt: Date = Date()
    ) {
        let namespaced = Self.namespaceDeadlines(parsed)
        deadlines = namespaced
        accountFullName = fullName ?? accountFullName
        lastSyncedAt = syncedAt
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        lastErrorSuggestsWebSyncFallback = false
        activeAuthMode = .ephemeralWebView
        connectionState = .connected(accountLabel: accountLabel)

        cache.save(
            Emas3CachePayload(
                sourceID: Self.keychainNamespace,
                accountLabel: accountLabel,
                fullName: fullName,
                authMode: .ephemeralWebView,
                deadlines: namespaced,
                syncedAt: syncedAt
            )
        )
        onDeadlinesUpdated?(namespaced)
    }

    public func disconnect() async {
        stopBackgroundSync()
        syncEngine.cancel()
        try? credentialStore.delete(service: Self.keychainService, account: Self.keychainAccount)
        cache.clear()
        deadlines = []
        accountFullName = nil
        lastSyncedAt = nil
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        lastErrorSuggestsWebSyncFallback = false
        activeAuthMode = nil
        connectionState = .disconnected
        onDeadlinesUpdated?([])
    }

    public func fetchDeadlines() async throws -> [AcademicDeadline] {
        if let stored = await loadStoredCredentialsAsync(), !stored.token.isEmpty {
            return try await fetchDeadlinesWithToken(stored)
        }

        if activeAuthMode == .ephemeralWebView {
            return try await syncViaEphemeralWebView()
        }

        connectionState = .disconnected
        return []
    }

    public func syncIfConnected(force: Bool = false) async {
        // Never spawn a background WebView automatically; only auto-sync REST token sessions.
        guard isConnected, activeAuthMode == .restToken, !isSyncing else { return }
        if !force, let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < minAutoSyncAge {
            return
        }
        _ = try? await fetchDeadlines()
    }

    // MARK: - Power-Saving Background Sync (Sleep-Aware, REST Only)

    public func startBackgroundSync() {
        guard !isBackgroundSyncRunning else { return }
        isBackgroundSyncRunning = true

        if isConnected && activeAuthMode == .restToken {
            Task { [weak self] in
                await self?.syncIfConnected(force: false)
            }
        }

        scheduleTimer()

        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.invalidateTimer()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isBackgroundSyncRunning else { return }
                self.scheduleTimer()
                await self.syncIfConnected(force: false)
            }
        }
    }

    public func stopBackgroundSync() {
        guard isBackgroundSyncRunning else { return }
        isBackgroundSyncRunning = false
        invalidateTimer()

        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    // MARK: - Pure Parsers (Unit-Testable)

    /// Parses Moodle 4.x `lib/ajax/service.php` batch responses or direct Moodle JSON payloads
    /// intercepted by `EphemeralWebSyncEngine`, returning namespaced `AcademicDeadline` entries.
    public static func parseWebSyncPayloads(
        _ payloads: [String: String],
        baseURL: URL = defaultBaseURL,
        now: Date = Date()
    ) throws -> [AcademicDeadline] {
        guard !payloads.isEmpty else {
            throw EphemeralWebSyncError.missingExpectedData("No EMAS 3 AJAX payloads were captured.")
        }

        var courses: [MoodleCourse] = []
        var events: [MoodleActionEvent] = []
        var assignments: [MoodleAssignment] = []
        var parsedAnyValidEnvelope = false

        for raw in payloads.values {
            guard let data = raw.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }

            let candidateObjects: [Any]
            if let batch = json as? [[String: Any]] {
                var unwrapped: [Any] = []
                for entry in batch {
                    let isError = (entry["error"] as? Bool) ?? false
                    if !isError, let inner = entry["data"] {
                        parsedAnyValidEnvelope = true
                        unwrapped.append(inner)
                    }
                }
                candidateObjects = unwrapped
            } else {
                candidateObjects = [json]
            }

            for candidate in candidateObjects {
                guard JSONSerialization.isValidJSONObject(candidate),
                      let subData = try? JSONSerialization.data(withJSONObject: candidate) else {
                    continue
                }

                if let parsedEvents = try? MoodleRESTClient.parseActionEvents(subData) {
                    parsedAnyValidEnvelope = true
                    events.append(contentsOf: parsedEvents.events)
                    continue
                }
                if let parsedAssignments = try? MoodleRESTClient.parseAssignments(subData) {
                    parsedAnyValidEnvelope = true
                    assignments.append(contentsOf: parsedAssignments)
                    continue
                }
                if let parsedCourses = try? MoodleRESTClient.parseCourses(subData) {
                    parsedAnyValidEnvelope = true
                    courses.append(contentsOf: parsedCourses)
                }
            }
        }

        guard parsedAnyValidEnvelope else {
            throw MoodleClientError.decodingError("Unable to decode EMAS 3 calendar or assignment payload from WebView.")
        }

        let merged = MoodleRESTClient.mergeDeadlines(
            campus: .ui,
            baseURL: baseURL,
            courses: courses,
            events: events,
            assignments: assignments,
            submissionStatuses: [:],
            now: now
        )
        return namespaceDeadlines(merged)
    }

    /// Prefixes EMAS 3 deadline IDs with `"emas3-"` so raw Moodle integer IDs never collide with SCELE IDs.
    public static func namespaceDeadlines(_ items: [AcademicDeadline]) -> [AcademicDeadline] {
        items.map { item in
            let namespacedID = item.id.hasPrefix(deadlineIDPrefix)
                ? item.id
                : "\(deadlineIDPrefix)\(item.id)"
            return AcademicDeadline(
                id: namespacedID,
                campus: .ui,
                courseCode: item.courseCode,
                courseName: item.courseName,
                title: item.title,
                dueDate: item.dueDate,
                submissionStatus: item.submissionStatus,
                sourceURL: item.sourceURL
            )
        }
    }

    public static func extractDisplayName(from html: String?) -> String? {
        guard let html, !html.isEmpty else { return nil }
        let pattern = #"<span[^>]*class="[^"]*usertext[^"]*"[^>]*>(.*?)</span>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        let rawName = ns.substring(with: match.range(at: 1))
        let cleaned = CampusIDResolver.stripHTMLTags(rawName)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func contextualizeErrorMessage(_ raw: String) -> String {
        raw.replacingOccurrences(of: "SCELE", with: "EMAS 3")
    }

    // MARK: - Internal Helpers

    private func validateAndPersist(token: String) async throws {
        let info = try await client.fetchSiteInfo(token: token)
        let label = info.username.isEmpty ? info.fullName : info.username
        let creds = LMSStoredCredentials(
            token: token,
            accountLabel: label,
            userId: info.userId,
            fullName: info.fullName
        )
        try saveStoredCredentials(creds)
        accountFullName = info.fullName
        activeAuthMode = .restToken
        connectionState = .connected(accountLabel: label)
        _ = try await fetchDeadlinesWithToken(creds)
    }

    /// Inbox, grades, forum posts and TA roles via the stored EMAS 3 token (REST mode only).
    public func fetchCampusExtrasWithToken(since: Date?, now: Date = Date()) async -> CampusExtrasSnapshot? {
        guard let stored = await loadStoredCredentialsAsync(), !stored.token.isEmpty else { return nil }
        let userID: Int
        if let cached = stored.userId {
            userID = cached
        } else if let info = try? await client.fetchSiteInfo(token: stored.token) {
            userID = info.userId
        } else {
            return nil
        }
        return await client.fetchCampusExtras(token: stored.token, userID: userID, source: .emas3, updatesSince: since, now: now)
    }

    private func fetchDeadlinesWithToken(_ stored: LMSStoredCredentials) async throws -> [AcademicDeadline] {
        isSyncing = true
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        lastErrorSuggestsWebSyncFallback = false
        defer { isSyncing = false }

        do {
            let userId: Int
            let fullName: String
            let label: String

            if let cachedId = stored.userId {
                userId = cachedId
                fullName = stored.fullName ?? stored.accountLabel
                label = stored.accountLabel
            } else {
                let info = try await client.fetchSiteInfo(token: stored.token)
                userId = info.userId
                fullName = info.fullName
                label = info.username.isEmpty ? info.fullName : info.username
                try? saveStoredCredentials(
                    LMSStoredCredentials(
                        token: stored.token,
                        accountLabel: label,
                        userId: userId,
                        fullName: fullName
                    )
                )
            }

            let rawFetched = try await client.fetchAllDeadlines(token: stored.token, userId: userId)
            let fetched = Self.namespaceDeadlines(rawFetched)
            let now = Date()

            deadlines = fetched
            accountFullName = fullName
            lastSyncedAt = now
            activeAuthMode = .restToken
            connectionState = .connected(accountLabel: label)

            cache.save(
                Emas3CachePayload(
                    sourceID: Self.keychainNamespace,
                    accountLabel: label,
                    fullName: fullName,
                    authMode: .restToken,
                    deadlines: fetched,
                    syncedAt: now
                )
            )
            onDeadlinesUpdated?(fetched)
            return fetched
        } catch let error as MoodleClientError {
            let message = Self.contextualizeErrorMessage(error.localizedDescription)
            lastError = message
            if case .invalidToken = error {
                connectionState = .error(message)
            }
            throw error
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    private func saveStoredCredentials(_ creds: LMSStoredCredentials) throws {
        guard let encoded = try? JSONEncoder().encode(creds) else {
            throw LMSTokenStoreError.encodingFailed
        }
        try credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
    }

    private func loadStoredCredentialsAsync() async -> LMSStoredCredentials? {
        let store = credentialStore
        let service = Self.keychainService
        let account = Self.keychainAccount
        guard let data = await CampusKeychainRead.offMain({ try? store.load(service: service, account: account) }) else {
            return nil
        }
        return try? JSONDecoder().decode(LMSStoredCredentials.self, from: data)
    }

    private func restoreOfflineState() {
        let cached = cache.load()
        if let cached {
            deadlines = cached.deadlines
            lastSyncedAt = cached.syncedAt
            accountFullName = cached.fullName
        }

        if let cached, cached.authMode == .ephemeralWebView {
            activeAuthMode = .ephemeralWebView
            connectionState = .connected(accountLabel: cached.accountLabel)
        } else {
            activeAuthMode = nil
            connectionState = .disconnected
        }

        let store = credentialStore
        let service = Self.keychainService
        let account = Self.keychainAccount
        let read: @Sendable () -> Data? = { try? store.load(service: service, account: account) }
        let apply: (Data?) -> Void = { [weak self] data in
            guard let self, let data,
                  let stored = try? JSONDecoder().decode(LMSStoredCredentials.self, from: data),
                  !stored.token.isEmpty else { return }
            self.accountFullName = stored.fullName ?? self.accountFullName
            self.activeAuthMode = .restToken
            self.connectionState = .connected(accountLabel: stored.accountLabel)
        }
        guard credentialRestore == .background else { return apply(read()) }
        let initial = connectionState
        credentialRestoreTask = Task { [weak self] in
            let data = await CampusKeychainRead.offMain(read)
            guard let self, self.connectionState == initial else { return }
            apply(data)
            if self.isBackgroundSyncRunning, self.isConnected, self.activeAuthMode == .restToken {
                await self.syncIfConnected(force: false)
            }
        }
    }

    private func scheduleTimer() {
        invalidateTimer()
        let timer = Timer(timeInterval: syncInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.syncIfConnected(force: false)
            }
        }
        timer.tolerance = 120
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    private func invalidateTimer() {
        syncTimer?.invalidate()
        syncTimer = nil
    }
}
