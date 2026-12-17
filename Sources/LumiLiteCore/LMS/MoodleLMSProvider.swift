import AppKit
import Foundation
import Observation

/// Evaluates real LMS deadlines into Lumi mascot alert states and compact live-strip urgency.
public enum LMSDeadlineAlertEvaluator {
    /// Returns the most urgent unsubmitted deadline within [-30 min, +3 hours] for the live notch strip.
    public static func urgentStripDeadline(
        from deadlines: [AcademicDeadline],
        now: Date = Date()
    ) -> AcademicDeadline? {
        deadlines
            .filter { !$0.isSubmitted }
            .filter {
                let delta = $0.dueDate.timeIntervalSince(now)
                return delta >= -30 * 60 && delta <= 3 * 3600
            }
            .sorted { $0.dueDate < $1.dueDate }
            .first
    }

    /// Maps the active LMS deadlines into the highest-priority `DeadlineAlertState` for the Lumi mascot.
    public static func primaryAlert(
        from deadlines: [AcademicDeadline],
        now: Date = Date(),
        language: AppLanguage = .en,
        isConnected: Bool
    ) -> DeadlineAlertState? {
        guard isConnected else { return nil }
        let unsubmitted = deadlines.filter { !$0.isSubmitted }

        // 1. Overdue within the last 48 hours
        if let overdue = unsubmitted
            .filter({ $0.dueDate <= now && now.timeIntervalSince($0.dueDate) <= 48 * 3600 })
            .sorted(by: { $0.dueDate > $1.dueDate })
            .first {
            return overdue.toDeadlineAlertState(now: now, language: language)
        }

        // 2. Soonest upcoming deadline within 96 hours (3d threshold)
        if let upcoming = unsubmitted
            .filter({ $0.dueDate > now && $0.dueDate.timeIntervalSince(now) <= 96 * 3600 })
            .sorted(by: { $0.dueDate < $1.dueDate })
            .first {
            return upcoming.toDeadlineAlertState(now: now, language: language)
        }

        // 3. Connected with no urgent/upcoming unsubmitted deadlines
        let isID = language == .id
        return DeadlineAlertState(
            tier: .allClear,
            title: isID ? "Semua tugas beres minggu ini" : "Nothing due this week",
            subtitle: isID ? "Tenang yang langka. Nikmati waktumu." : "A rare calm. Enjoy it.",
            course: "",
            dueDate: nil,
            isSimulated: false
        )
    }
}

public enum MoodleSessionAuthMode: String, Codable, Equatable, Sendable {
    case restToken
    case ephemeralWebView
}

@MainActor
@Observable
open class MoodleLMSProvider: LMSProvider {
    public let campus: CampusProfile
    public let baseURL: URL
    public var providerName: String { campus.lmsName }
    public var securityKeyGuideURL: URL { baseURL.appendingPathComponent("user/managetoken.php") }

    public private(set) var connectionState: CampusConnectionState = .disconnected
    public private(set) var deadlines: [AcademicDeadline] = []
    public private(set) var accountFullName: String? = nil
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil
    public private(set) var lastErrorSuggestsSecurityKey: Bool = false
    public private(set) var activeAuthMode: MoodleSessionAuthMode? = nil

    public var onDeadlinesUpdated: (([AcademicDeadline]) -> Void)?
    /// Raw Inbox/Grades/Forum/TA bundle captured by the dashboard script during an ephemeral SSO sync.
    public var onCampusExtrasPayload: ((CampusExtrasSource, String) -> Void)?

    public var campusExtrasSource: CampusExtrasSource { campus == .ugm ? .elok : .scele }

    private let client: MoodleRESTClient
    private let tokenStore: any LMSTokenStore
    private let cache: LMSOfflineCache
    private let syncEngine: (any EphemeralWebSyncRunning)?

    private let credentialRestore: CampusCredentialRestore
    /// Background Keychain read started by `init` (`.background` only); tests await it.
    public private(set) var credentialRestoreTask: Task<Void, Never>?
    public func waitForCredentialRestore() async { await credentialRestoreTask?.value }

    private var syncTimer: Timer?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var isBackgroundSyncRunning = false

    /// Power-saving periodic sync interval (45 minutes, within 30-60 min budget).
    private let syncInterval: TimeInterval = 45 * 60
    private let minAutoSyncAge: TimeInterval = 15 * 60

    public init(
        campus: CampusProfile,
        baseURL: URL,
        tokenStore: any LMSTokenStore = KeychainLMSTokenStore(),
        cache: LMSOfflineCache = LMSOfflineCache(),
        transport: any URLDataTransport = URLSession.shared,
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        credentialRestore: CampusCredentialRestore = .immediate
    ) {
        self.credentialRestore = credentialRestore
        self.campus = campus
        self.baseURL = baseURL
        self.tokenStore = tokenStore
        self.cache = cache
        self.client = MoodleRESTClient(baseURL: baseURL, campus: campus, transport: transport)
        self.syncEngine = syncEngine

        restoreOfflineState()
    }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    // MARK: - LMSProvider Protocol

    public func connect() async throws {
        let store = tokenStore
        let campus = self.campus
        guard let stored = try await CampusKeychainRead.offMainThrowing({ try store.load(for: campus) }) else {
            connectionState = .disconnected
            return
        }
        try await validateAndPersist(token: stored.token)
    }

    public func connectWithCredentials(username: String, password: String) async throws {
        connectionState = .connecting
        isSyncing = true
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        defer { isSyncing = false }

        do {
            let token = try await client.authenticateWithCredentials(username: username, password: password)
            try await validateAndPersist(token: token)
        } catch let error as MoodleClientError {
            lastError = error.localizedDescription
            lastErrorSuggestsSecurityKey = error.suggestsSecurityKeyFallback
            connectionState = .error(error.localizedDescription)
            throw error
        } catch {
            lastError = error.localizedDescription
            connectionState = .error(error.localizedDescription)
            throw error
        }
    }

    public func connectWithToken(_ rawToken: String) async throws {
        let cleaned = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            let err = MoodleClientError.invalidToken("Paste a valid Moodle Security Key / Token.")
            lastError = err.localizedDescription
            connectionState = .error(err.localizedDescription)
            throw err
        }

        connectionState = .connecting
        isSyncing = true
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        defer { isSyncing = false }

        do {
            try await validateAndPersist(token: cleaned)
        } catch let error as MoodleClientError {
            lastError = error.localizedDescription
            lastErrorSuggestsSecurityKey = error.suggestsSecurityKeyFallback
            connectionState = .error(error.localizedDescription)
            throw error
        } catch {
            lastError = error.localizedDescription
            connectionState = .error(error.localizedDescription)
            throw error
        }
    }

    public func connectWithSSOWebSync(now: Date = Date()) async throws {
        connectionState = .connecting
        isSyncing = true
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        defer { isSyncing = false }

        do {
            let engine = syncEngine ?? EphemeralWebSyncEngine()
            let source: MoodleDashboardAJAXSource = (campus == .ugm) ? .elokUGM : .sceleUI
            let script = MoodleDashboardAJAXHelper.makeDashboardAJAXScript(allowedHosts: [baseURL.host ?? source.host])
            let request = EphemeralWebSyncRequest(
                title: "Sign in to \(source.displayName)",
                startURL: baseURL.appendingPathComponent("my/"),
                allowedHosts: source.ssoAllowedHosts,
                userScripts: [
                    EphemeralUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
                ],
                cookiesTargetURL: baseURL,
                completionHostSuffixes: [baseURL.host ?? source.host],
                requiredPayloadKeys: [MoodleDashboardAJAXHelper.ajaxPayloadKey],
                capturePageHTMLOnCompletion: true,
                timeout: 300
            )
            let result = try await engine.run(request: request)
            let parsed = try MoodleDashboardAJAXHelper.parseDashboardCapture(
                ajaxPayloads: Array(result.interceptedPayloads.values),
                fallbackHTML: result.pageHTML,
                campus: campus,
                baseURL: baseURL,
                idPrefix: source.deadlineIDPrefix,
                now: now
            )
            let displayName = MoodleDashboardAJAXHelper.extractDisplayName(from: result.pageHTML)
            let label = displayName ?? (campus == .ugm ? "SSO UGM" : "SSO UI")
            if let extras = result.interceptedPayloads[CampusExtrasParser.ajaxPayloadKey] {
                onCampusExtrasPayload?(campusExtrasSource, extras)
            }
            applyEphemeralSSOSync(
                deadlines: parsed.deadlines,
                accountLabel: label,
                fullName: displayName,
                syncedAt: now
            )
        } catch {
            lastError = error.localizedDescription
            connectionState = .error(error.localizedDescription)
            throw error
        }
    }

    public func applyEphemeralSSOSync(
        deadlines: [AcademicDeadline],
        accountLabel: String,
        fullName: String? = nil,
        syncedAt: Date = Date()
    ) {
        self.deadlines = deadlines
        self.accountFullName = fullName ?? self.accountFullName
        self.lastSyncedAt = syncedAt
        self.lastError = nil
        self.lastErrorSuggestsSecurityKey = false
        self.activeAuthMode = .ephemeralWebView
        self.connectionState = .connected(accountLabel: accountLabel)
        cache.save(
            LMSCachePayload(
                campus: campus,
                accountLabel: accountLabel,
                fullName: fullName,
                deadlines: deadlines,
                syncedAt: syncedAt,
                isEphemeralSSOSync: true
            )
        )
        onDeadlinesUpdated?(deadlines)
    }

    public func disconnect() async {
        stopBackgroundSync()
        syncEngine?.cancel()
        try? tokenStore.delete(for: campus)
        cache.clear(for: campus)
        deadlines = []
        accountFullName = nil
        lastSyncedAt = nil
        lastError = nil
        lastErrorSuggestsSecurityKey = false
        activeAuthMode = nil
        connectionState = .disconnected
        onDeadlinesUpdated?([])
    }

    public func fetchDeadlines() async throws -> [AcademicDeadline] {
        let store = tokenStore
        let campus = self.campus
        guard let stored = try await CampusKeychainRead.offMainThrowing({ try store.load(for: campus) }) else {
            connectionState = .disconnected
            return []
        }

        isSyncing = true
        lastError = nil
        lastErrorSuggestsSecurityKey = false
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
                try? tokenStore.save(
                    LMSStoredCredentials(token: stored.token, accountLabel: label, userId: userId, fullName: fullName),
                    for: campus
                )
            }

            let fetched = try await client.fetchAllDeadlines(token: stored.token, userId: userId)
            let now = Date()
            self.deadlines = fetched
            self.accountFullName = fullName
            self.lastSyncedAt = now
            self.connectionState = .connected(accountLabel: label)

            cache.save(
                LMSCachePayload(
                    campus: campus,
                    accountLabel: label,
                    fullName: fullName,
                    deadlines: fetched,
                    syncedAt: now
                )
            )
            onDeadlinesUpdated?(fetched)
            return fetched
        } catch let error as MoodleClientError {
            lastError = error.localizedDescription
            if case .invalidToken = error {
                connectionState = .error(error.localizedDescription)
            }
            throw error
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled {
                return deadlines
            }
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Inbox, grades, forum posts and TA roles via the stored Moodle token (REST mode only).
    /// Returns nil when there is no token (ephemeral SSO mode gets extras from the WebView bundle).
    public func fetchCampusExtrasWithToken(since: Date?, now: Date = Date()) async -> CampusExtrasSnapshot? {
        let store = tokenStore
        let campus = self.campus
        guard let stored = await CampusKeychainRead.offMain({ try? store.load(for: campus) }),
              !stored.token.isEmpty else { return nil }
        let userID: Int
        if let cached = stored.userId {
            userID = cached
        } else if let info = try? await client.fetchSiteInfo(token: stored.token) {
            userID = info.userId
        } else {
            return nil
        }
        return await client.fetchCampusExtras(
            token: stored.token,
            userID: userID,
            source: campusExtrasSource,
            updatesSince: since,
            now: now
        )
    }

    public func syncIfConnected(force: Bool = false) async {
        guard isConnected, activeAuthMode != .ephemeralWebView, !isSyncing else { return }
        if !force, let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < minAutoSyncAge {
            return
        }
        _ = try? await fetchDeadlines()
    }

    // MARK: - Power-Saving Background Sync (Sleep-Aware)

    public func startBackgroundSync() {
        guard !isBackgroundSyncRunning else { return }
        isBackgroundSyncRunning = true

        if isConnected {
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
        try tokenStore.save(creds, for: campus)
        self.accountFullName = info.fullName
        self.activeAuthMode = .restToken
        self.connectionState = .connected(accountLabel: label)
        _ = try await fetchDeadlines()
    }

    private func restoreOfflineState() {
        let cached = cache.load(for: campus)
        if let cached {
            self.deadlines = cached.deadlines
            self.lastSyncedAt = cached.syncedAt
            self.accountFullName = cached.fullName
        }

        if let cached, cached.isEphemeralSSOSync {
            self.activeAuthMode = .ephemeralWebView
            self.connectionState = .connected(accountLabel: cached.accountLabel)
        } else {
            self.activeAuthMode = nil
            self.connectionState = .disconnected
        }

        let store = tokenStore
        let campus = self.campus
        let read: @Sendable () -> LMSStoredCredentials? = { try? store.load(for: campus) }
        let apply: (LMSStoredCredentials?) -> Void = { [weak self] stored in
            guard let self, let stored, !stored.token.isEmpty else { return }
            self.accountFullName = stored.fullName ?? self.accountFullName
            self.activeAuthMode = .restToken
            self.connectionState = .connected(accountLabel: stored.accountLabel)
        }
        guard credentialRestore == .background else { return apply(read()) }
        let initial = connectionState
        credentialRestoreTask = Task { [weak self] in
            let stored = await CampusKeychainRead.offMain(read)
            guard let self, self.connectionState == initial else { return }
            apply(stored)
            if self.isBackgroundSyncRunning, self.isConnected {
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

public final class SceleUIProvider: MoodleLMSProvider {
    public static let defaultBaseURL = URL(string: "https://scele.cs.ui.ac.id")!

    public init(
        tokenStore: any LMSTokenStore = KeychainLMSTokenStore(),
        cache: LMSOfflineCache = LMSOfflineCache(),
        transport: any URLDataTransport = URLSession.shared,
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        credentialRestore: CampusCredentialRestore = .immediate
    ) {
        super.init(
            campus: .ui,
            baseURL: Self.defaultBaseURL,
            tokenStore: tokenStore,
            cache: cache,
            transport: transport,
            syncEngine: syncEngine,
            credentialRestore: credentialRestore
        )
    }
}

public final class ElokUGMProvider: MoodleLMSProvider {
    public static let defaultBaseURL = URL(string: "https://elok.ugm.ac.id")!

    public init(
        tokenStore: any LMSTokenStore = KeychainLMSTokenStore(),
        cache: LMSOfflineCache = LMSOfflineCache(),
        transport: any URLDataTransport = URLSession.shared,
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        credentialRestore: CampusCredentialRestore = .immediate
    ) {
        super.init(
            campus: .ugm,
            baseURL: Self.defaultBaseURL,
            tokenStore: tokenStore,
            cache: cache,
            transport: transport,
            syncEngine: syncEngine,
            credentialRestore: credentialRestore
        )
    }
}
