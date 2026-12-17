import Foundation
import Testing
import WebKit
@testable import LumiLiteCore

private func tempDir(_ tag: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(tag)-\(UUID().uuidString)")
}

private func isolatedDefaults() -> UserDefaults {
    let name = "lumilite.tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

/// Holds `runSequence` open until the test releases (or cancels) it, like a user signing in.
@MainActor
private final class HeldSequenceEngine: EphemeralWebSequenceRunning {
    var isActive = false
    var sequences: [EphemeralWebSequenceRequest] = []
    var cancelCount = 0
    var bringToFrontCount = 0
    private var pending: CheckedContinuation<EphemeralWebSequenceResult, Error>?

    func run(request: EphemeralWebSyncRequest) async throws -> EphemeralWebSyncResult {
        throw EphemeralWebSyncError.alreadyRunning
    }

    func runSequence(_ sequence: EphemeralWebSequenceRequest) async throws -> EphemeralWebSequenceResult {
        sequences.append(sequence)
        isActive = true
        return try await withCheckedThrowingContinuation { pending = $0 }
    }

    func release(_ result: EphemeralWebSequenceResult) {
        isActive = false
        pending?.resume(returning: result)
        pending = nil
    }

    func cancel() {
        cancelCount += 1
        isActive = false
        pending?.resume(throwing: EphemeralWebSyncError.cancelled)
        pending = nil
    }

    func bringToFront() {
        bringToFrontCount += 1
    }
}

/// Stands in for the Keychain; records whether any read happened on the main thread.
private final class ThreadSpyScheduleStore: ScheduleCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private let data: Data?
    private var _loads = 0
    private var _mainThreadLoads = 0
    var loads: Int { lock.withLock { _loads } }
    var mainThreadLoads: Int { lock.withLock { _mainThreadLoads } }
    init(_ data: Data?) { self.data = data }
    func save(_ data: Data, service: String, account: String) throws {}
    func load(service: String, account: String) throws -> Data? {
        let onMain = Thread.isMainThread
        return lock.withLock {
            _loads += 1
            if onMain { _mainThreadLoads += 1 }
            return data
        }
    }
    func delete(service: String, account: String) throws {}
}

private final class ThreadSpyTokenStore: LMSTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private let creds: LMSStoredCredentials?
    private var _loads = 0
    private var _mainThreadLoads = 0
    var loads: Int { lock.withLock { _loads } }
    var mainThreadLoads: Int { lock.withLock { _mainThreadLoads } }
    init(_ creds: LMSStoredCredentials?) { self.creds = creds }
    func save(_ credentials: LMSStoredCredentials, for campus: CampusProfile) throws {}
    func load(for campus: CampusProfile) throws -> LMSStoredCredentials? {
        let onMain = Thread.isMainThread
        return lock.withLock {
            _loads += 1
            if onMain { _mainThreadLoads += 1 }
            return creds
        }
    }
    func delete(for campus: CampusProfile) throws {}
}

private func json(_ object: [String: Any]) -> Data {
    try! JSONSerialization.data(withJSONObject: object)
}

@Suite("Campus single-flight SSO + async Keychain")
@MainActor
struct CampusSingleFlightTests {

    private func makeService(_ engine: HeldSequenceEngine) -> UnifiedCampusSSOSyncService {
        UnifiedCampusSSOSyncService(
            sequenceEngine: engine,
            scheduleCache: ScheduleOfflineCache(directoryURL: tempDir("sched")),
            lmsCache: LMSOfflineCache(directoryURL: tempDir("lms")),
            emas3Cache: Emas3OfflineCache(directoryURL: tempDir("emas")),
            itbCache: ITBLMSOfflineCache(directoryURL: tempDir("itb"))
        )
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            await Task.yield()
        }
    }

    // MARK: Service single-flight

    @Test func twoParallelSyncsShareOneSession() async throws {
        let engine = HeldSequenceEngine()
        let service = makeService(engine)
        let options = UnifiedCampusSyncOptions(campus: .ui, uiFacultyMode: .fasilkom, includeSIBANGKU: true)

        let first = Task { try await service.sync(options: options) }
        await waitUntil { engine.sequences.count == 1 }
        let second = Task { try await service.sync(options: options) }
        await waitUntil { service.coalescedCallCount == 1 }

        #expect(service.isSyncing)
        #expect(engine.sequences.count == 1)
        engine.release(EphemeralWebSequenceResult(stepOutcomes: []))

        let r1 = try await first.value
        let r2 = try await second.value
        #expect(r1 == r2)
        #expect(engine.sequences.count == 1)
        #expect(service.coalescedCallCount == 1)
        #expect(!service.isSyncing)
    }

    @Test func cancelReleasesLockAndResetsSyncing() async throws {
        let engine = HeldSequenceEngine()
        let service = makeService(engine)
        let options = UnifiedCampusSyncOptions(campus: .ugm)

        let first = Task { try await service.sync(options: options) }
        await waitUntil { engine.sequences.count == 1 }
        service.cancel()
        await #expect(throws: (any Error).self) { try await first.value }
        #expect(!service.isSyncing)
        #expect(service.lastError == nil)
        #expect(engine.cancelCount >= 1)

        // The lock is free: the next request opens a fresh (single) session.
        let again = Task { try await service.sync(options: options) }
        await waitUntil { engine.sequences.count == 2 }
        engine.release(EphemeralWebSequenceResult(stepOutcomes: []))
        _ = try await again.value
        #expect(engine.sequences.count == 2)
    }

    // MARK: Engine: one WKWebView + one data store, process-wide gate

    private func threeStepSequence() -> EphemeralWebSequenceRequest {
        let blank = URL(string: "about:blank")!
        return EphemeralWebSequenceRequest(
            windowTitle: "Login via SSO UI",
            allowedHosts: ["sso.ui.ac.id"],
            steps: [
                EphemeralWebSyncStep(id: "ui-slcm", title: "SLCM", startURL: blank, timeout: 60),
                EphemeralWebSyncStep(id: "ui-scele", title: "SCELE", startURL: blank, timeout: 60),
                EphemeralWebSyncStep(id: "ui-sibangku", title: "SIBANGKU", startURL: blank, timeout: 60)
            ]
        )
    }

@MainActor
enum EphemeralWebSyncGateTestLock {
    private static var locked = false
    private static var waiters: [CheckedContinuation<Void, Never>] = []

    static func withLock<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        while locked {
            await withCheckedContinuation { waiters.append($0) }
        }
        locked = true
        defer {
            locked = false
            if !waiters.isEmpty {
                waiters.removeFirst().resume()
            }
        }
        return try await body()
    }
}

    @Test func sequenceReusesOneWebViewAndStoreThenTearsDown() async {
        await EphemeralWebSyncGateTestLock.withLock {
            let engine = EphemeralWebSyncEngine(presentsWindow: false)
            weak var weakWebView: WKWebView?
            autoreleasepool {
                engine.startSequenceForTesting(threeStepSequence())
                weakWebView = engine.activeWebViewForTesting
                let webViewID = engine.webViewIdentityForTesting
                let storeID = engine.dataStoreIdentityForTesting
                #expect(webViewID != nil && storeID != nil)
                #expect(EphemeralWebSyncEngine.isAnySessionActive)

                engine.advanceSequenceForTesting(result: EphemeralWebSyncResult())
                #expect(engine.currentStepIndexForTesting == 1)
                #expect(engine.webViewIdentityForTesting == webViewID)
                #expect(engine.dataStoreIdentityForTesting == storeID)

                engine.advanceSequenceForTesting(result: EphemeralWebSyncResult())
                #expect(engine.currentStepIndexForTesting == 2)
                #expect(engine.webViewIdentityForTesting == webViewID)
                #expect(engine.dataStoreIdentityForTesting == storeID)

                engine.advanceSequenceForTesting(result: EphemeralWebSyncResult())
            }
            #expect(!engine.isActive)
            #expect(engine.dataStoreIdentityForTesting == nil)
            #expect(engine.teardownCount == 1)
            #expect(weakWebView == nil)
        }
    }

    @Test func secondEngineCannotOpenAWindowWhileOneIsActive() async {
        await EphemeralWebSyncGateTestLock.withLock {
            let first = EphemeralWebSyncEngine(presentsWindow: false)
            let second = EphemeralWebSyncEngine(presentsWindow: false)
            first.startSequenceForTesting(threeStepSequence())
            #expect(EphemeralWebSyncEngine.isAnySessionActive)

            await #expect(throws: EphemeralWebSyncError.alreadyRunning) {
                _ = try await second.runSequence(threeStepSequence())
            }
            await #expect(throws: EphemeralWebSyncError.alreadyRunning) {
                _ = try await second.run(request: EphemeralWebSyncRequest(title: "SIBANGKU", startURL: URL(string: "about:blank")!, timeout: 1))
            }
            #expect(!second.hasWebViewReference)
            #expect(!second.hasWindowReference)

            // Closing the window cancels, destroys the WebView and frees the gate.
            first.simulateWindowCloseForTesting()
            #expect(!first.isActive)
            #expect(!first.hasWebViewReference)
            #expect(first.dataStoreIdentityForTesting == nil)
            #expect(first.teardownCount == 1)
            #expect(!EphemeralWebSyncEngine.isAnySessionActive)
        }
    }

    @Test func sibangkuReadAgainIsIgnoredWhileASessionRuns() async {
        await EphemeralWebSyncGateTestLock.withLock {
            let hub = CampusHubStore(
                campus: .ui,
                customizationDirectory: tempDir("cust"),
                extrasCache: CampusExtrasOfflineCache(directoryURL: tempDir("extras")),
                sibangkuCache: SibangkuOfflineCache(directoryURL: tempDir("sib")),
                freshTracker: CampusFreshTracker(defaults: isolatedDefaults())
            )
            let running = EphemeralWebSyncEngine(presentsWindow: false)
            running.startSequenceForTesting(threeStepSequence())
            await hub.refreshSibangku()
            #expect(hub.sibangkuState == .idle)
            running.teardown()
        }
    }

    // MARK: Navigation policy + safe diagnostics

    @Test func policyKeepsMainFrameOnAllowlistButLetsSubframesLoad() {
        let allowed = UnifiedCampusSSOSyncService.uiSSOHosts
        let captcha = URL(string: "https://www.google.com/recaptcha/api2/anchor")!
        #expect(EphemeralWebSyncEngine.resolveNavigationActionPolicy(url: captcha, allowedHosts: allowed, isMainFrame: false) == .allow)
        #expect(EphemeralWebSyncEngine.resolveNavigationActionPolicy(url: captcha, allowedHosts: allowed, isMainFrame: true) == .cancel)
        #expect(EphemeralWebSyncEngine.resolveNavigationActionPolicy(
            url: URL(string: "http://www.google.com/x")!, allowedHosts: allowed, isMainFrame: false) == .cancel)
        #expect(EphemeralWebSyncEngine.resolveNavigationActionPolicy(
            url: URL(string: "https://academic.ui.ac.id/main")!, allowedHosts: allowed, isMainFrame: true) == .allow)
    }

    @Test func casTicketHopIsNotTreatedAsSignedIn() {
        #expect(EphemeralWebSyncEngine.isCASTicketCallback(URL(string: "https://scele.cs.ui.ac.id/login/index.php?authCAS=CAS&ticket=ST-1-abc")!))
        #expect(EphemeralWebSyncEngine.isCASTicketCallback(URL(string: "https://ujian.cs.ui.ac.id/?ticket=ST-9")!))
        #expect(!EphemeralWebSyncEngine.isCASTicketCallback(URL(string: "https://scele.cs.ui.ac.id/my/")!))
        #expect(!EphemeralWebSyncEngine.isCASTicketCallback(URL(string: "https://x.ui.ac.id/?noticket=1")!))
        let safe = EphemeralWebSyncEngine.safeLocation(URL(string: "https://sso.ui.ac.id/cas/login?service=x&ticket=ST-secret#frag")!)
        #expect(safe == "sso.ui.ac.id/cas/login")
        #expect(!safe.contains("ST-secret"))
    }

    // MARK: Plans: UI one door, UGM sequential, SIBANGKU isolation, ITB untouched

    @Test func fasilkomPlanIsOneSequenceWithSibangkuLastAndAutoSSO() {
        let plan = UnifiedCampusSSOSyncService.buildPlan(options: UnifiedCampusSyncOptions(
            campus: .ui, uiFacultyMode: .fasilkom, includeUIEmas3: true, includeSIBANGKU: true))
        #expect(plan.stepIDs == [.slcmSchedule, .sceleLMS, .emas3LMS, .sibangkuExams])
        let hosts = plan.sequenceRequest.allowedHosts
        for host in ["sso.ui.ac.id", "academic.ui.ac.id", "slcm.ui.ac.id", "scele.cs.ui.ac.id", "emas3.ui.ac.id", "ujian.cs.ui.ac.id"] {
            #expect(EphemeralWebSyncEngine.isHostAllowed(host, allowedDomains: hosts), "\(host)")
        }
        #expect(plan.sequenceRequest.steps[1].startURL.absoluteString == "https://scele.cs.ui.ac.id/login/index.php?authCAS=CAS")
        #expect(plan.sequenceRequest.steps[2].startURL.absoluteString == "https://emas3.ui.ac.id/login/index.php?authCAS=CAS")
        for step in plan.sequenceRequest.steps {
            #expect(step.userScripts.contains { $0.source.contains("lumi-sso-continue") }, "\(step.id)")
        }
    }

    @Test func nonFasilkomNeverReachesSceleOrSibangku() {
        let plan = UnifiedCampusSSOSyncService.buildPlan(options: UnifiedCampusSyncOptions(
            campus: .ui, uiFacultyMode: .nonFasilkom, includeSIBANGKU: true))
        #expect(plan.stepIDs == [.emas3LMS])
        #expect(!EphemeralWebSyncEngine.isHostAllowed("slcm.ui.ac.id", allowedDomains: plan.sequenceRequest.allowedHosts))
        #expect(!EphemeralWebSyncEngine.isHostAllowed("scele.cs.ui.ac.id", allowedDomains: plan.sequenceRequest.allowedHosts))
        #expect(!EphemeralWebSyncEngine.isHostAllowed("ujian.cs.ui.ac.id", allowedDomains: plan.sequenceRequest.allowedHosts))
    }

    @Test func ugmPlanSyncsElokAndSimasterInOneSessionWithoutSibangku() async throws {
        let plan = UnifiedCampusSSOSyncService.buildPlan(options: UnifiedCampusSyncOptions(campus: .ugm, includeSIBANGKU: true))
        #expect(plan.stepIDs == [.elokLMS, .simasterSchedule])
        #expect(!plan.stepIDs.contains(.sibangkuExams))
        let hosts = plan.sequenceRequest.allowedHosts
        for host in ["sso.ugm.ac.id", "elok.ugm.ac.id", "simaster.ugm.ac.id", "oauth.simaster.ugm.ac.id"] {
            #expect(EphemeralWebSyncEngine.isHostAllowed(host, allowedDomains: hosts), "\(host)")
        }
        #expect(!EphemeralWebSyncEngine.isHostAllowed("ujian.cs.ui.ac.id", allowedDomains: hosts))
        #expect(!EphemeralWebSyncEngine.isHostAllowed("evilugm.ac.id", allowedDomains: hosts))
        #expect(!CampusExamsGate.isSibangkuAvailable(campus: .ugm, uiFacultyMode: .fasilkom))

        // Service: both steps in one sequence call; failures are reported per step.
        let engine = HeldSequenceEngine()
        let service = makeService(engine)
        let task = Task { try await service.sync(options: UnifiedCampusSyncOptions(campus: .ugm, includeSIBANGKU: true)) }
        await waitUntil { engine.sequences.count == 1 }
        #expect(engine.sequences[0].steps.map(\.id) == ["ugm-elok", "ugm-simaster"])
        engine.release(EphemeralWebSequenceResult(stepOutcomes: [
            EphemeralWebStepOutcome(stepID: "ugm-elok", result: nil, errorMessage: "timeout"),
            EphemeralWebStepOutcome(stepID: "ugm-simaster", result: nil, errorMessage: "timeout")
        ]))
        let report = try await task.value
        #expect(Set(report.stepErrors.keys) == [.elokLMS, .simasterSchedule])
        #expect(report.sibangkuSnapshot == nil)
        #expect(engine.sequences.count == 1)
    }

    @Test func itbPlanIsUnchanged() {
        let plan = UnifiedCampusSSOSyncService.buildPlan(options: UnifiedCampusSyncOptions(campus: .itb, includeSIBANGKU: true))
        #expect(plan.stepIDs == [.sixSchedule, .edunexLMS])
        let hosts = plan.sequenceRequest.allowedHosts
        #expect(!EphemeralWebSyncEngine.isHostAllowed("sso.ui.ac.id", allowedDomains: hosts))
        #expect(!EphemeralWebSyncEngine.isHostAllowed("sso.ugm.ac.id", allowedDomains: hosts))
        for step in plan.sequenceRequest.steps {
            #expect(!step.userScripts.contains { $0.source.contains("lumi-sso-continue") })
        }
    }

    // MARK: Keychain never read on the main thread at init (flag = true)

    private func presentFlags(_ service: String, _ account: String) -> KeychainPresenceFlags {
        let flags = KeychainPresenceFlags(defaults: isolatedDefaults())
        flags.set(KeychainPresenceFlags.campusKey(service, account), present: true)
        return flags
    }

    @Test func scheduleProvidersRestoreTokensOffTheMainThread() async {
        let slcmSpy = ThreadSpyScheduleStore(json(["accountLabel": "SSO UI", "cookies": [], "savedAt": 0]))
        let slcm = SlcmUIProvider(
            credentialStore: GatedScheduleCredentialStore(base: slcmSpy, flags: presentFlags(SlcmUIProvider.keychainService, SlcmUIProvider.keychainAccount)),
            cache: ScheduleOfflineCache(directoryURL: tempDir("slcm")),
            credentialRestore: .background
        )
        #expect(slcmSpy.mainThreadLoads == 0)
        await slcm.waitForCredentialRestore()
        #expect(slcmSpy.loads == 1)
        #expect(slcmSpy.mainThreadLoads == 0)
        #expect(slcm.connectionState == .connected(accountLabel: "SSO UI"))

        let simasterSpy = ThreadSpyScheduleStore(json(["accountLabel": "SSO UGM", "cookies": [], "savedAt": 0]))
        let simaster = SimasterUGMProvider(
            credentialStore: GatedScheduleCredentialStore(base: simasterSpy, flags: presentFlags(SimasterUGMProvider.keychainService, SimasterUGMProvider.keychainAccount)),
            cache: ScheduleOfflineCache(directoryURL: tempDir("simaster")),
            credentialRestore: .background
        )
        await simaster.waitForCredentialRestore()
        #expect(simasterSpy.loads == 1)
        #expect(simasterSpy.mainThreadLoads == 0)
        #expect(simaster.connectionState == .connected(accountLabel: "SSO UGM"))

        let sixSpy = ThreadSpyScheduleStore(json(["khongguanCookie": "abc", "accountLabel": "INA", "savedAt": 0]))
        let six = SixITBScheduleProvider(
            campus: .itb,
            credentialStore: GatedScheduleCredentialStore(base: sixSpy, flags: presentFlags(SixITBScheduleProvider.keychainService, SixITBScheduleProvider.keychainAccount)),
            cache: ScheduleOfflineCache(directoryURL: tempDir("six")),
            credentialRestore: .background
        )
        await six.waitForCredentialRestore()
        #expect(sixSpy.loads == 1)
        #expect(sixSpy.mainThreadLoads == 0)
        #expect(six.connectionState == .connected(accountLabel: "INA"))
    }

    @Test func lmsProvidersRestoreTokensOffTheMainThread() async {
        let tokenSpy = ThreadSpyTokenStore(LMSStoredCredentials(token: "t", accountLabel: "npm", fullName: "Ana"))
        let flags = KeychainPresenceFlags(defaults: isolatedDefaults())
        flags.set(KeychainPresenceFlags.campusKey("com.lumilite.lms.ui", "moodle_token"), present: true)
        let scele = SceleUIProvider(
            tokenStore: GatedLMSTokenStore(base: tokenSpy, flags: flags),
            cache: LMSOfflineCache(directoryURL: tempDir("scele")),
            credentialRestore: .background
        )
        #expect(tokenSpy.mainThreadLoads == 0)
        await scele.waitForCredentialRestore()
        #expect(tokenSpy.loads == 1)
        #expect(tokenSpy.mainThreadLoads == 0)
        #expect(scele.isConnected)
        #expect(scele.accountFullName == "Ana")

        let emasData = try! JSONEncoder().encode(LMSStoredCredentials(token: "e", accountLabel: "npm"))
        let emasSpy = ThreadSpyScheduleStore(emasData)
        let emas = Emas3UIProvider(
            credentialStore: GatedScheduleCredentialStore(base: emasSpy, flags: presentFlags(Emas3UIProvider.keychainService, Emas3UIProvider.keychainAccount)),
            cache: Emas3OfflineCache(directoryURL: tempDir("emas3")),
            credentialRestore: .background
        )
        await emas.waitForCredentialRestore()
        #expect(emasSpy.loads == 1)
        #expect(emasSpy.mainThreadLoads == 0)
        #expect(emas.isConnected)

        let edunexSpy = ThreadSpyScheduleStore(json(["accessToken": "x", "accountLabel": "135", "fullName": "Budi", "nim": "135"]))
        let edunex = EdunexITBProvider(
            campus: .itb,
            credentialStore: GatedScheduleCredentialStore(base: edunexSpy, flags: presentFlags(EdunexITBProvider.keychainService, EdunexITBProvider.keychainAccount)),
            cache: ITBLMSOfflineCache(directoryURL: tempDir("edunex")),
            credentialRestore: .background
        )
        await edunex.waitForCredentialRestore()
        #expect(edunexSpy.loads == 1)
        #expect(edunexSpy.mainThreadLoads == 0)
        #expect(edunex.connectionState == .connected(accountLabel: "135"))
    }
}
