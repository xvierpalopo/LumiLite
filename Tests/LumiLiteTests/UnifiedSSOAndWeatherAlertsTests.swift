import Foundation
import Testing
@testable import LumiLiteCore

// MARK: - Deterministic Test Doubles

@MainActor
private final class MockSequenceWebSyncEngine: EphemeralWebSequenceRunning {
    var isActive: Bool = false
    var capturedSingleRequests: [EphemeralWebSyncRequest] = []
    var capturedSequences: [EphemeralWebSequenceRequest] = []
    var cancelCount: Int = 0
    var sequenceHandler: (EphemeralWebSequenceRequest) throws -> EphemeralWebSequenceResult

    init(sequenceHandler: @escaping (EphemeralWebSequenceRequest) throws -> EphemeralWebSequenceResult) {
        self.sequenceHandler = sequenceHandler
    }

    func run(request: EphemeralWebSyncRequest) async throws -> EphemeralWebSyncResult {
        capturedSingleRequests.append(request)
        return EphemeralWebSyncResult(finalURL: request.startURL)
    }

    func runSequence(_ sequence: EphemeralWebSequenceRequest) async throws -> EphemeralWebSequenceResult {
        capturedSequences.append(sequence)
        isActive = true
        defer { isActive = false }
        return try sequenceHandler(sequence)
    }

    func cancel() {
        cancelCount += 1
        isActive = false
    }
}

@Suite("UnifiedSSOAndWeatherAlertsTests")
@MainActor
struct UnifiedSSOAndWeatherAlertsTests {

    // MARK: - 1. Unified 1-Door SSO Plan Routing (UI Fasilkom vs Non-Fasilkom, UGM, ITB)

    @Test("UI .fasilkom unified SSO plan includes SLCM + SCELE (+ EMAS 3 when enabled) in one session")
    func uiFasilkomUnifiedPlan() {
        let defaultPlan = UnifiedCampusSSOSyncService.buildPlan(
            options: UnifiedCampusSyncOptions(campus: .ui, uiFacultyMode: .fasilkom, includeUIEmas3: false)
        )
        #expect(defaultPlan.stepIDs == [.slcmSchedule, .sceleLMS])
        #expect(defaultPlan.primaryButtonTitleID == "Login via SSO UI")
        #expect(defaultPlan.sequenceRequest.steps.count == 2)
        #expect(!defaultPlan.sequenceRequest.allowedHosts.contains("emas3.ui.ac.id"))

        let withEmas3 = UnifiedCampusSSOSyncService.buildPlan(
            options: UnifiedCampusSyncOptions(campus: .ui, uiFacultyMode: .fasilkom, includeUIEmas3: true)
        )
        #expect(withEmas3.stepIDs == [.slcmSchedule, .sceleLMS, .emas3LMS])
        #expect(withEmas3.sequenceRequest.steps.count == 3)
        #expect(withEmas3.sequenceRequest.allowedHosts.contains("emas3.ui.ac.id"))
    }

    @Test("UI .nonFasilkom unified SSO plan includes EMAS 3 ONLY and zero SCELE/SLCM requests/hosts")
    func uiNonFasilkomUnifiedPlanExcludesScele() {
        let plan = UnifiedCampusSSOSyncService.buildPlan(
            options: UnifiedCampusSyncOptions(campus: .ui, uiFacultyMode: .nonFasilkom, includeUIEmas3: true)
        )
        #expect(plan.stepIDs == [.emas3LMS])
        #expect(!plan.stepIDs.contains(.sceleLMS))
        #expect(!plan.stepIDs.contains(.slcmSchedule))
        #expect(!plan.sequenceRequest.allowedHosts.contains("scele.cs.ui.ac.id"))
        for step in plan.sequenceRequest.steps {
            #expect(!step.startURL.absoluteString.contains("scele.cs.ui.ac.id"))
            #expect(!step.allowedHosts.contains("scele.cs.ui.ac.id"))
        }
    }

    @Test("UGM unified SSO plan uses eLOK /login/index.php?authCAS=CAS + SIMASTER portal without signin_proses or managetoken.php")
    func ugmUnifiedPlanSkipsManageToken() {
        let plan = UnifiedCampusSSOSyncService.buildPlan(
            options: UnifiedCampusSyncOptions(campus: .ugm)
        )
        #expect(plan.stepIDs == [.elokLMS, .simasterSchedule])
        #expect(plan.primaryButtonTitleID == "Login via SSO UGM")
        #expect(plan.sequenceRequest.steps.count == 2)
        #expect(plan.sequenceRequest.steps[0].startURL.absoluteString == "https://elok.ugm.ac.id/login/index.php?authCAS=CAS")
        #expect(plan.sequenceRequest.steps[1].startURL.absoluteString == "https://simaster.ugm.ac.id/")
        #expect(plan.sequenceRequest.steps[1].notFoundFallbackURL?.absoluteString == "https://simaster.ugm.ac.id/")
        for step in plan.sequenceRequest.steps {
            #expect(!step.startURL.absoluteString.contains("managetoken.php"))
            #expect(!step.startURL.absoluteString.contains("signin_proses"))
        }
        #expect(SimasterUGMProvider.casEntrypointURL.absoluteString == "https://simaster.ugm.ac.id/")
        #expect(SimasterUGMProvider.makeSyncRequest().startURL.absoluteString == "https://simaster.ugm.ac.id/")
    }

    @Test("ITB unified SSO plan includes SIX + Edunex, and MS Teams only when enabled")
    func itbUnifiedPlanRespectsTeamsToggle() {
        let basePlan = UnifiedCampusSSOSyncService.buildPlan(
            options: UnifiedCampusSyncOptions(campus: .itb, includeITBTeams: false)
        )
        #expect(basePlan.stepIDs == [.sixSchedule, .edunexLMS])
        #expect(basePlan.primaryButtonTitleID == "Login via INA / MS365 ITB")

        let withTeams = UnifiedCampusSSOSyncService.buildPlan(
            options: UnifiedCampusSyncOptions(campus: .itb, includeITBTeams: true)
        )
        #expect(withTeams.stepIDs == [.sixSchedule, .edunexLMS, .teamsLMS])
    }

    // MARK: - 2. Moodle Dashboard AJAX Parsing & DOM Fallback

    @Test("MoodleDashboardAJAXHelper parses service.php batch JSON for eLOK UGM, SCELE UI, and EMAS 3 UI")
    func moodleDashboardAJAXBatchParsing() throws {
        let now = Date(timeIntervalSince1970: 1_765_700_000)
        let dueEpoch = Int(now.addingTimeInterval(3 * 3600).timeIntervalSince1970)
        let batchJSON = """
        [
          {
            "error": false,
            "data": {
              "events": [
                {
                  "id": 9101,
                  "instance": 401,
                  "modulename": "assign",
                  "name": "Laporan Praktikum 4",
                  "timesort": \(dueEpoch),
                  "course": {
                    "id": 77,
                    "shortname": "CSGE602022",
                    "fullname": "Sistem Operasi"
                  },
                  "action": {
                    "url": "https://elok.ugm.ac.id/mod/assign/view.php?id=8801"
                  }
                }
              ],
              "lastid": 9101
            }
          },
          {
            "error": false,
            "data": {
              "courses": [
                {
                  "id": 77,
                  "shortname": "CSGE602022",
                  "fullname": "Sistem Operasi"
                }
              ]
            }
          }
        ]
        """

        let elokCapture = try MoodleDashboardAJAXHelper.parseDashboardCapture(
            ajaxPayloads: [batchJSON],
            fallbackHTML: nil,
            campus: .ugm,
            baseURL: MoodleDashboardAJAXSource.elokUGM.baseURL,
            idPrefix: "",
            now: now
        )
        #expect(elokCapture.usedDOMFallback == false)
        #expect(elokCapture.deadlines.count == 1)
        #expect(elokCapture.deadlines[0].id == "assign-401")
        #expect(elokCapture.deadlines[0].campus == .ugm)
        #expect(elokCapture.deadlines[0].title == "Laporan Praktikum 4")

        let emasCapture = try MoodleDashboardAJAXHelper.parseDashboardCapture(
            ajaxPayloads: [batchJSON],
            fallbackHTML: nil,
            campus: .ui,
            baseURL: MoodleDashboardAJAXSource.emas3UI.baseURL,
            idPrefix: Emas3UIProvider.deadlineIDPrefix,
            now: now
        )
        #expect(emasCapture.usedDOMFallback == false)
        #expect(emasCapture.deadlines.count == 1)
        #expect(emasCapture.deadlines[0].id == "emas3-assign-401")
    }

    @Test("MoodleDashboardAJAXHelper falls back to /my/ timeline DOM when AJAX fails")
    func moodleDashboardDOMFallback() throws {
        let now = Date(timeIntervalSince1970: 1_765_700_000)
        let dueEpoch = Int(now.addingTimeInterval(5 * 3600).timeIntervalSince1970)
        let html = """
        <html>
          <body>
            <span class="usertext">Evans Kano</span>
            <div data-region="event-list-item" data-event-id="5512" data-timestamp="\(dueEpoch)">
              <div class="event-name-container">
                <a href="https://elok.ugm.ac.id/mod/assign/view.php?id=9902">Tugas 5 Basis Data</a>
                <small class="mb-0">MII-2201 Basis Data</small>
              </div>
            </div>
          </body>
        </html>
        """

        let capture = try MoodleDashboardAJAXHelper.parseDashboardCapture(
            ajaxPayloads: [#"[{"error":true}]"#],
            fallbackHTML: html,
            campus: .ugm,
            baseURL: MoodleDashboardAJAXSource.elokUGM.baseURL,
            idPrefix: "",
            now: now
        )
        #expect(capture.usedDOMFallback == true)
        #expect(capture.deadlines.count == 1)
        #expect(capture.deadlines[0].id == "dom-event-5512")
        #expect(capture.deadlines[0].title == "Tugas 5 Basis Data")
        #expect(capture.deadlines[0].courseName == "MII-2201 Basis Data")
        #expect(MoodleDashboardAJAXHelper.extractDisplayName(from: html) == "Evans Kano")
    }

    @Test("UnifiedCampusSSOSyncService executes 1-door UGM sync and caches SIMASTER + eLOK offline")
    func unifiedUGMSyncEndToEnd() async throws {
        let now = Date(timeIntervalSince1970: 1_765_700_000)
        let dueEpoch = Int(now.addingTimeInterval(4 * 3600).timeIntervalSince1970)

        let simasterHTML = """
        <table>
          <tr><th colspan="4">Senin</th></tr>
          <tr><td>1</td><td>08:00 - 09:40</td><td>MII-2201 Basis Data</td><td>Gedung A</td></tr>
        </table>
        """
        let elokAJAX = """
        [{"error":false,"data":{"events":[{"id":777,"instance":301,"modulename":"assign","name":"Kuis eLOK","timesort":\(dueEpoch),"course":{"id":10,"shortname":"MII-2201","fullname":"Basis Data"}}],"lastid":777}}]
        """

        let mockEngine = MockSequenceWebSyncEngine { sequence in
            #expect(sequence.steps.count == 2)
            return EphemeralWebSequenceResult(stepOutcomes: [
                EphemeralWebStepOutcome(
                    stepID: UnifiedSyncServiceStepID.simasterSchedule.rawValue,
                    result: EphemeralWebSyncResult(
                        interceptedPayloads: ["mhs_jadwal_kuliah/content": simasterHTML],
                        pageHTML: simasterHTML
                    )
                ),
                EphemeralWebStepOutcome(
                    stepID: UnifiedSyncServiceStepID.elokLMS.rawValue,
                    result: EphemeralWebSyncResult(
                        interceptedPayloads: [MoodleDashboardAJAXHelper.ajaxPayloadKey: elokAJAX],
                        pageHTML: #"<span class="usertext">Budi UGM</span>"#
                    )
                )
            ])
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumilite-unified-ugm-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scheduleCache = ScheduleOfflineCache(directoryURL: tempDir)
        let lmsCache = LMSOfflineCache(directoryURL: tempDir)
        let service = UnifiedCampusSSOSyncService(
            sequenceEngine: mockEngine,
            scheduleCache: scheduleCache,
            lmsCache: lmsCache
        )

        let report = try await service.sync(
            options: UnifiedCampusSyncOptions(campus: .ugm),
            now: now
        )

        #expect(mockEngine.capturedSequences.count == 1)
        #expect(report.completedStepIDs == [.elokLMS, .simasterSchedule])
        #expect(report.syncedSessions.count == 1)
        #expect(report.syncedDeadlines.count == 1)
        #expect(scheduleCache.load(for: "ugm")?.sessions.count == 1)
        #expect(lmsCache.load(for: .ugm)?.isEphemeralSSOSync == true)
    }

    @Test("UGM 404 detection catches UGMFW NOT FOUND and partial SIMASTER failure preserves eLOK deadlines")
    func ugmSimaster404FallbackAndPartialFailurePreservesElokDeadlines() async throws {
        let now = Date(timeIntervalSince1970: 1_765_700_000)
        let dueEpoch = Int(now.addingTimeInterval(4 * 3600).timeIntervalSince1970)

        let notFoundHTML = "<html><head><title>UGMFW — NOT FOUND</title></head><body><h1>404 NOT FOUND</h1></body></html>"
        #expect(SimasterUGMProvider.isNotFoundPageHTML(notFoundHTML) == true)
        #expect(
            EphemeralWebSyncEngine.isNotFoundPage(
                title: "UGMFW — NOT FOUND",
                bodyText: "Not Found",
                url: URL(string: "https://simaster.ugm.ac.id/ugmfw/signin_simaster/signin_proses")
            ) == true
        )
        #expect(
            EphemeralWebSyncEngine.isNotFoundPage(
                title: "SIMASTER UGM: Verifikasi",
                bodyText: "Masukkan kode verifikasi",
                url: URL(string: "https://simaster.ugm.ac.id/ugmfw/signin_simaster/signin_proses")
            ) == false
        )
        #expect(SimasterUGMProvider.isNotFoundPageHTML("<table><tr><td>Senin</td></tr></table>") == false)

        let elokAJAX = """
        [{"error":false,"data":{"events":[{"id":777,"instance":301,"modulename":"assign","name":"Kuis eLOK","timesort":\(dueEpoch),"course":{"id":10,"shortname":"MII-2201","fullname":"Basis Data"}}],"lastid":777}}]
        """

        let mockEngine = MockSequenceWebSyncEngine { sequence in
            #expect(sequence.steps.count == 2)
            return EphemeralWebSequenceResult(stepOutcomes: [
                EphemeralWebStepOutcome(
                    stepID: UnifiedSyncServiceStepID.elokLMS.rawValue,
                    result: EphemeralWebSyncResult(
                        interceptedPayloads: [MoodleDashboardAJAXHelper.ajaxPayloadKey: elokAJAX],
                        pageHTML: #"<span class="usertext">Budi UGM</span>"#
                    )
                ),
                EphemeralWebStepOutcome(
                    stepID: UnifiedSyncServiceStepID.simasterSchedule.rawValue,
                    result: EphemeralWebSyncResult(pageHTML: notFoundHTML)
                )
            ])
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumilite-unified-ugm-404-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scheduleCache = ScheduleOfflineCache(directoryURL: tempDir)
        let lmsCache = LMSOfflineCache(directoryURL: tempDir)
        let service = UnifiedCampusSSOSyncService(
            sequenceEngine: mockEngine,
            scheduleCache: scheduleCache,
            lmsCache: lmsCache
        )

        let report = try await service.sync(
            options: UnifiedCampusSyncOptions(campus: .ugm),
            now: now
        )

        #expect(report.completedStepIDs == [.elokLMS])
        #expect(report.syncedDeadlines.count == 1)
        #expect(report.stepErrors[.simasterSchedule] != nil)
        #expect(lmsCache.load(for: .ugm)?.deadlines.count == 1)
    }

    // MARK: - 3. EphemeralWebSyncEngine Teardown

    @Test("EphemeralWebSyncEngine clears WebView and window references on teardown")
    func ephemeralEngineTeardown() {
        let engine = EphemeralWebSyncEngine(presentsWindow: false)
        let req = EphemeralWebSyncRequest(
            title: "Test Teardown",
            startURL: URL(string: "about:blank")!,
            timeout: 30
        )
        engine.startSessionForTesting(request: req)
        #expect(engine.isActive == true)
        #expect(engine.hasWebViewReference == true)

        engine.teardown()
        #expect(engine.isActive == false)
        #expect(engine.hasWebViewReference == false)
        #expect(engine.hasWindowReference == false)
        #expect(engine.registeredHandlerCount == 0)
        #expect(engine.teardownCount == 1)
    }

    @Test("EphemeralWebSyncEngine ignores -999 and WebKitErrorDomain 102 without closing active session")
    func ephemeralEngineIgnoresRedirectCancellationErrors() {
        let cancelledErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled, userInfo: nil)
        let webKit102Err = NSError(domain: "WebKitErrorDomain", code: 102, userInfo: [
            NSLocalizedDescriptionKey: "Frame load interrupted"
        ])
        let realErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: nil)

        #expect(EphemeralWebSyncEngine.isIgnorableNavigationError(cancelledErr) == true)
        #expect(EphemeralWebSyncEngine.isIgnorableNavigationError(webKit102Err) == true)
        #expect(EphemeralWebSyncEngine.isIgnorableNavigationError(realErr) == false)

        let engine = EphemeralWebSyncEngine(presentsWindow: false)
        let req = EphemeralWebSyncRequest(
            title: "Redirect Test",
            startURL: URL(string: "about:blank")!,
            timeout: 30
        )
        engine.startSessionForTesting(request: req)
        engine.simulateNavigationFailureForTesting(cancelledErr)
        engine.simulateNavigationFailureForTesting(webKit102Err)
        #expect(engine.isActive == true)
        #expect(engine.teardownCount == 0)

        engine.teardown()
    }

    @Test("EphemeralWebSyncEngine upgrades allowed http:// CAS callback URLs to https://")
    func ephemeralEngineUpgradesAllowedHTTPToHTTPS() {
        let allowed: Set<String> = ["simaster.ugm.ac.id", "sso.ugm.ac.id"]
        let httpCallback = URL(string: "http://simaster.ugm.ac.id/ugmfw/signin_simaster/signin_proses?ticket=ST-123")!
        let decision = EphemeralWebSyncEngine.resolveNavigationActionPolicy(
            url: httpCallback,
            allowedHosts: allowed,
            isMainFrame: true
        )
        #expect(decision == .upgradeToHTTPS(URL(string: "https://simaster.ugm.ac.id/ugmfw/signin_simaster/signin_proses?ticket=ST-123")!))

        let disallowedHTTP = URL(string: "http://evil.example.com/login")!
        #expect(
            EphemeralWebSyncEngine.resolveNavigationActionPolicy(
                url: disallowedHTTP,
                allowedHosts: allowed,
                isMainFrame: true
            ) == .cancel
        )
    }

    @Test("SIMASTER positive-proof auth classifier holds verification/challenge pages even outside /login")
    func simasterPositiveProofHoldsVerificationPages() {
        let captchaHTML = """
        <html><body>
          <img id="captchaView" src="/captcha/img" />
          <input id="captcha" name="captcha" type="text" />
          <button type="submit">Proses</button>
        </body></html>
        """
        #expect(
            SimasterUGMProvider.classifyPageAuthState(
                url: URL(string: "https://simaster.ugm.ac.id/ugmfw/signin_simaster/signin_proses"),
                title: "Verifikasi",
                html: captchaHTML
            ) == .waitingForAuthOrVerification(reason: "auth-or-verification")
        )

        let numericChallengeHTML = """
        <html><body>
          <p>Masukkan angka verifikasi</p>
          <input id="kode_verifikasi" name="otp" inputmode="numeric" />
        </body></html>
        """
        #expect(
            SimasterUGMProvider.classifyPageAuthState(
                url: URL(string: "https://simaster.ugm.ac.id/verifikasi_angka"),
                title: "Verifikasi Angka",
                html: numericChallengeHTML
            ) == .waitingForAuthOrVerification(reason: "auth-or-verification")
        )

        // Page with no /login in path and no dashboard shell must still wait
        #expect(
            SimasterUGMProvider.classifyPageAuthState(
                url: URL(string: "https://simaster.ugm.ac.id/loading"),
                title: "Loading",
                html: "<html><body><div>Please wait...</div></body></html>"
            ) == .waitingForAuthOrVerification(reason: "awaiting-dashboard-proof")
        )

        let dashboardHTML = """
        <html><body>
          <nav id="px-demo-nav"><a href="https://simaster.ugm.ac.id/ugmfw/signin/signout_proses/">Logout</a></nav>
        </body></html>
        """
        #expect(
            SimasterUGMProvider.classifyPageAuthState(
                url: URL(string: "https://simaster.ugm.ac.id/portal/beranda/"),
                title: "Beranda",
                html: dashboardHTML
            ) == .authenticatedDashboard
        )

        let scheduleShellHTML = """
        <html><body>
          <select id="sesiId" name="sesiId"><option value="abc">Genap</option></select>
          <div id="content-detail"><table></table></div>
        </body></html>
        """
        #expect(
            SimasterUGMProvider.classifyPageAuthState(
                url: URL(string: "https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/"),
                title: "Jadwal Kuliah",
                html: scheduleShellHTML
            ) == .authenticatedSchedulePage
        )
    }

    @Test("SIMASTER sync distinguishes synced (0 classes) from failed with safe diagnostics")
    func simasterSyncedEmptyVsFailedSafeDiagnostics() async throws {
        let now = Date(timeIntervalSince1970: 1_765_700_000)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumilite-simaster-empty-vs-fail-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scheduleCache = ScheduleOfflineCache(directoryURL: tempDir)
        let lmsCache = LMSOfflineCache(directoryURL: tempDir)
        let credStore = InMemoryScheduleCredentialStore()

        // Case A: Authenticated schedule page with 0 classes in active semester -> synced
        let emptyScheduleHTML = """
        <div id="content-detail">
          <table class="table"><thead><tr><th>No</th><th>Kode MK</th></tr></thead><tbody></tbody></table>
        </div>
        """
        let emptyEngine = MockSequenceWebSyncEngine { _ in
            EphemeralWebSequenceResult(stepOutcomes: [
                EphemeralWebStepOutcome(
                    stepID: UnifiedSyncServiceStepID.elokLMS.rawValue,
                    result: EphemeralWebSyncResult(pageHTML: #"<div data-region="event-list-item" data-event-id="1" data-timestamp="1765710000"><a href="https://elok.ugm.ac.id/mod/assign/view.php?id=1">Tugas 1</a></div>"#)
                ),
                EphemeralWebStepOutcome(
                    stepID: UnifiedSyncServiceStepID.simasterSchedule.rawValue,
                    result: EphemeralWebSyncResult(
                        finalURL: SimasterUGMProvider.schedulePageURL,
                        lastHTTPStatusCode: 200,
                        interceptedPayloads: ["/akademik/mhs_jadwal_kuliah/content/": emptyScheduleHTML],
                        pageHTML: emptyScheduleHTML
                    )
                )
            ])
        }

        let simasterEmptyProvider = SimasterUGMProvider(
            syncEngine: emptyEngine,
            credentialStore: credStore,
            cache: scheduleCache
        )
        let serviceEmpty = UnifiedCampusSSOSyncService(
            sequenceEngine: emptyEngine,
            scheduleCache: scheduleCache,
            lmsCache: lmsCache
        )
        let emptyReport = try await serviceEmpty.sync(
            options: UnifiedCampusSyncOptions(campus: .ugm),
            scheduleProvider: simasterEmptyProvider,
            now: now
        )
        #expect(emptyReport.completedStepIDs == [.elokLMS, .simasterSchedule])
        #expect(emptyReport.syncedSessions.isEmpty)
        #expect(simasterEmptyProvider.connectionState == .connected(accountLabel: "SSO UGM"))
        #expect(simasterEmptyProvider.lastSyncedAt == now)
        #expect(simasterEmptyProvider.lastError == nil)
        #expect(serviceEmpty.lastError == nil)

        // Case B: Unauthenticated/challenge page leaked into result -> failed with safe diagnostic (no token/cookie/HTML)
        let secretQueryURL = URL(string: "https://simaster.ugm.ac.id/ugmfw/signin_simaster/signin_proses?ticket=ST-SECRET-TOKEN")!
        let failEngine = MockSequenceWebSyncEngine { _ in
            EphemeralWebSequenceResult(stepOutcomes: [
                EphemeralWebStepOutcome(
                    stepID: UnifiedSyncServiceStepID.elokLMS.rawValue,
                    result: EphemeralWebSyncResult(pageHTML: #"<div data-region="event-list-item" data-event-id="1" data-timestamp="1765710000"><a href="https://elok.ugm.ac.id/mod/assign/view.php?id=1">Tugas 1</a></div>"#)
                ),
                EphemeralWebStepOutcome(
                    stepID: UnifiedSyncServiceStepID.simasterSchedule.rawValue,
                    result: EphemeralWebSyncResult(
                        finalURL: secretQueryURL,
                        lastHTTPStatusCode: 403,
                        pageHTML: #"<html><body><input id="captcha" /></body></html>"#
                    )
                )
            ])
        }

        let simasterFailProvider = SimasterUGMProvider(
            syncEngine: failEngine,
            credentialStore: InMemoryScheduleCredentialStore(),
            cache: ScheduleOfflineCache(directoryURL: tempDir.appendingPathComponent("fail"))
        )
        let serviceFail = UnifiedCampusSSOSyncService(
            sequenceEngine: failEngine,
            scheduleCache: ScheduleOfflineCache(directoryURL: tempDir.appendingPathComponent("fail")),
            lmsCache: lmsCache
        )
        let failReport = try await serviceFail.sync(
            options: UnifiedCampusSyncOptions(campus: .ugm),
            scheduleProvider: simasterFailProvider,
            now: now
        )
        #expect(failReport.completedStepIDs == [.elokLMS])
        let simErr = try #require(failReport.stepErrors[.simasterSchedule])
        #expect(simErr.contains("HTTP 403"))
        #expect(simErr.contains("/ugmfw/signin_simaster/signin_proses"))
        #expect(!simErr.contains("ST-SECRET-TOKEN"))
        #expect(!simErr.contains("<html>"))
        #expect(serviceFail.lastError?.contains("SIMASTER:") == true)
    }

    // MARK: - 4. Proactive Weather Alerts (Rainy Today, Hot Today, High UV Today)

    @Test("Rain, heat and UV that already passed today do not raise an evening alert")
    func proactiveWeatherAlertsIgnoreHoursThatAlreadyPassed() {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 7 * 3600)
        df.dateFormat = "yyyy-MM-dd'T'HH:mm"
        func kinds(at time: String) -> [ProactiveWeatherAlertKind] {
            let now = df.date(from: "2026-12-25T\(time)")!
            let snapshot = WeatherSnapshot(
                location: .defaultUIDepok,
                bmkgAreaName: "Depok",
                current: OpenMeteoCurrentSummary(temperatureC: 26, apparentTemperatureC: 28, weatherCode: 3, dailyHighC: 35, dailyLowC: 24, uvIndex: 0),
                hourly: (0..<24).map { h in
                    let afternoon = h == 14
                    return HourlyWeatherPoint(
                        date: df.date(from: String(format: "2026-12-25T%02d:00", h))!, hourLabel: "\(h)",
                        temperatureC: afternoon ? 35 : 26, weatherCode: afternoon ? 63 : 3,
                        precipitationProbability: afternoon ? 90 : 10, precipitationMM: afternoon ? 8 : 0
                    )
                },
                daily: [DailyWeatherDay(id: "2026-12-25", date: now, weatherCode: 63, tempMaxC: 35, tempMinC: 24, precipitationProbabilityMax: 90, precipitationSumMM: 8, uvIndexMax: 9)],
                nowHourIndex: 0,
                utcOffsetSeconds: 7 * 3600,
                slots: [],
                rainWindows: [],
                alert: RainAlertSummary(headline: "", detail: ""),
                sourceNames: ["Open-Meteo"]
            )
            return ProactiveWeatherAlertEvaluator.evaluate(snapshot: snapshot, alertsEnabled: true, now: now).map(\.kind)
        }
        #expect(kinds(at: "08:00") == [.rainyToday, .hotToday, .highUVToday])
        #expect(kinds(at: "21:37").isEmpty)
    }

    @Test("ProactiveWeatherAlertEvaluator triggers Rainy, Hot, High UV, respects toggle, and deduplicates per day")
    func proactiveWeatherAlertEvaluationAndDedup() {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 7 * 3600)
        df.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let now = df.date(from: "2026-12-15T10:00")!
        let nextDay = df.date(from: "2026-12-16T09:00")!

        let snapshot = WeatherSnapshot(
            location: .defaultUIDepok,
            bmkgAreaName: "Depok",
            current: OpenMeteoCurrentSummary(
                temperatureC: 35.0,
                apparentTemperatureC: 37.0,
                weatherCode: 61,
                dailyHighC: 35.5,
                dailyLowC: 25.0,
                uvIndex: 9.0
            ),
            hourly: [
                HourlyWeatherPoint(
                    date: now.addingTimeInterval(2 * 3600),
                    hourLabel: "12",
                    temperatureC: 35.0,
                    apparentTemperatureC: 37.0,
                    weatherCode: 61,
                    precipitationProbability: 80,
                    precipitationMM: 2.0,
                    rainChance: 0.80
                )
            ],
            daily: [
                DailyWeatherDay(
                    id: "2026-12-15",
                    date: now,
                    weatherCode: 61,
                    tempMaxC: 35.5,
                    tempMinC: 25.0,
                    precipitationProbabilityMax: 80,
                    precipitationSumMM: 6.0,
                    uvIndexMax: 9.2
                )
            ],
            nowHourIndex: 0,
            utcOffsetSeconds: 7 * 3600,
            slots: [],
            rainWindows: [],
            alert: RainAlertSummary(headline: "Rain", detail: "Later"),
            sourceNames: ["BMKG"]
        )

        // Disabled toggle suppresses all alerts
        let suppressed = ProactiveWeatherAlertEvaluator.evaluate(
            snapshot: snapshot,
            alertsEnabled: false,
            now: now
        )
        #expect(suppressed.isEmpty)

        // Enabled triggers all 3 kinds
        let monitor = WeatherMonitor()
        monitor.proactiveAlertsEnabled = true
        var callbackKinds: [ProactiveWeatherAlertKind] = []
        monitor.onProactiveWeatherAlert = { alert in
            callbackKinds.append(alert.kind)
        }

        let firstRun = monitor.evaluateProactiveAlerts(for: snapshot, now: now)
        #expect(Set(firstRun.map(\.kind)) == [.rainyToday, .hotToday, .highUVToday])
        // First alert is delivered immediately while remaining alerts are queued sequentially.
        #expect(callbackKinds == [firstRun[0].kind])

        // Same day re-evaluation is deduplicated (0 new alerts)
        let secondRun = monitor.evaluateProactiveAlerts(for: snapshot, now: now.addingTimeInterval(3600))
        #expect(secondRun.isEmpty)

        // Next day triggers again
        let nextDayRun = monitor.evaluateProactiveAlerts(for: snapshot, now: nextDay)
        #expect(!nextDayRun.isEmpty)

        // Preview factory works for all 3 kinds without mutating daily dedup keys
        for kind in ProactiveWeatherAlertKind.allCases {
            let sample = monitor.triggerPreviewAlert(kind, language: .en, now: now)
            #expect(sample.kind == kind)
            #expect(sample.isPreview == true)
        }
    }

    // MARK: - 5. 1-Tab Academic Mapping & Proactive Weather Alert Geometry

    @Test("1-tab Academic dock mapping collapses .classes/.deadlines and preserves legacy visibility")
    func academicHubSingleTabMapping() throws {
        #expect(NavGroup.campus.dockPages == [.deadlines])
        #expect(LumiPage.classes.canonicalDockPage == .deadlines)
        #expect(LumiPage.classes.resolvedAcademicSubTab == .schedule)
        #expect(LumiPage.deadlines.resolvedAcademicSubTab == .tasks)

        let defaults = LumiSettings()
        #expect(defaults.visiblePages(in: .campus) == [.deadlines])
        #expect(defaults.allVisiblePages.filter { $0.group == .campus } == [.deadlines])

        // Legacy JSON hiding only "classes" must still keep Academic Hub visible
        let legacyOnlyClassesHidden = Data(#"{"hiddenPages":["classes"]}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(LumiSettings.self, from: legacyOnlyClassesHidden)
        #expect(decodedLegacy.visiblePages(in: .campus) == [.deadlines])

        let suiteName = "com.lumilite.tests.academichub.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        defer { ud.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: ud, key: "test.academichub.settings")
        store.setPageVisible(.deadlines, visible: false)
        #expect(store.settings.visiblePages(in: .campus).isEmpty)
        #expect(store.settings.hiddenPages.contains("classes"))
        #expect(store.settings.hiddenPages.contains("deadlines"))

        store.setPageVisible(.deadlines, visible: true)
        #expect(store.settings.visiblePages(in: .campus) == [.deadlines])
    }

    @Test("ProactiveWeatherAlert expands cleanly across all 4 dock edges and collapses back to idle")
    func proactiveWeatherAlertLayoutAcrossEdges() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 32)
        let sample = ProactiveWeatherAlert.previewSample(kind: .rainyToday, language: .id)

        for edge in NotchDockEdge.allCases {
            var s = LumiSettings()
            s.applyDockPosition(edge: edge, offset: 0)

            let alertLayout = NotchGeometryEngine.computeLayout(
                metrics: metrics,
                settings: s,
                mode: .alert(.weatherProactive(sample)),
                hasActiveLiveStrip: false
            )
            #expect(alertLayout.bodyWidth >= 380)
            #expect(alertLayout.bodyHeight >= 80)
            #expect(NotchGeometryEngine.expandDirection(for: alertLayout.dockMode) == edge.expandDirection)

            let idleLayout = NotchGeometryEngine.computeLayout(
                metrics: metrics,
                settings: s,
                mode: .idle,
                hasActiveLiveStrip: false
            )
            if edge == .top || edge == .bottom {
                #expect(idleLayout.bodyHeight <= 38)
            } else {
                #expect(idleLayout.bodyWidth < idleLayout.bodyHeight)
            }
        }
    }
}
