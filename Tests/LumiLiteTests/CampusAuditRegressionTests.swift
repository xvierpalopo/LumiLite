import Foundation
import Testing
@testable import LumiLiteCore

private func auditTempDir(_ tag: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("audit-\(tag)-\(UUID().uuidString)")
}

private func auditIsolatedDefaults() -> UserDefaults {
    let name = "lumilite.audit.tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

@MainActor
private final class FocusTrackingSequenceEngine: EphemeralWebSequenceRunning {
    var isActive = false
    var bringToFrontCount = 0
    var cancelCount = 0
    private var pending: CheckedContinuation<EphemeralWebSequenceResult, Error>?

    func run(request: EphemeralWebSyncRequest) async throws -> EphemeralWebSyncResult {
        throw EphemeralWebSyncError.alreadyRunning
    }

    func runSequence(_ sequence: EphemeralWebSequenceRequest) async throws -> EphemeralWebSequenceResult {
        isActive = true
        return try await withCheckedThrowingContinuation { pending = $0 }
    }

    func release() {
        isActive = false
        pending?.resume(returning: EphemeralWebSequenceResult(stepOutcomes: []))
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

private final class MainThreadGuardScheduleStore: ScheduleCredentialStore, @unchecked Sendable {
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

private final class MainThreadGuardTokenStore: LMSTokenStore, @unchecked Sendable {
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

private final class ScriptedHTTPTransport: URLDataTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: @Sendable (URLRequest, Int) throws -> (Data, HTTPURLResponse)
    private var _callCount = 0
    var callCount: Int { lock.withLock { _callCount } }

    init(_ handler: @escaping @Sendable (URLRequest, Int) throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let idx = lock.withLock {
            let current = _callCount
            _callCount += 1
            return current
        }
        return try handler(request, idx)
    }
}

@Suite("Campus Track 1B Audit Regressions")
@MainActor
struct CampusAuditRegressionTests {

    // MARK: - B-01 & B-05: bringToFront

    @Test func unifiedSyncBringToFrontOnlyForwardsWhileSyncing() async throws {
        let engine = FocusTrackingSequenceEngine()
        let service = UnifiedCampusSSOSyncService(
            sequenceEngine: engine,
            scheduleCache: ScheduleOfflineCache(directoryURL: auditTempDir("sched")),
            lmsCache: LMSOfflineCache(directoryURL: auditTempDir("lms")),
            emas3Cache: Emas3OfflineCache(directoryURL: auditTempDir("emas")),
            itbCache: ITBLMSOfflineCache(directoryURL: auditTempDir("itb"))
        )

        service.bringToFront()
        #expect(engine.bringToFrontCount == 0)

        let task = Task { try await service.sync(options: UnifiedCampusSyncOptions(campus: .ugm)) }
        for _ in 0..<100 where !engine.isActive { await Task.yield() }

        service.bringToFront()
        #expect(engine.bringToFrontCount == 1)

        engine.release()
        _ = try await task.value
        service.bringToFront()
        #expect(engine.bringToFrontCount == 1)
    }

    // MARK: - B-02 & B-06: Engine Stability

    @Test func duplicateCollectAndFinishAdvancesStepOnlyOnce() async {
        await CampusSingleFlightTests.EphemeralWebSyncGateTestLock.withLock {
            let engine = EphemeralWebSyncEngine(presentsWindow: false)
            let blank = URL(string: "about:blank")!
            let seq = EphemeralWebSequenceRequest(
                windowTitle: "Test",
                allowedHosts: ["sso.ui.ac.id"],
                steps: [
                    EphemeralWebSyncStep(id: "s0", title: "Step 0", startURL: blank, timeout: 60),
                    EphemeralWebSyncStep(id: "s1", title: "Step 1", startURL: blank, timeout: 60),
                    EphemeralWebSyncStep(id: "s2", title: "Step 2", startURL: blank, timeout: 60)
                ],
                totalTimeout: 360
            )
            engine.startSequenceForTesting(seq)
            #expect(engine.currentStepIndexForTesting == 0)

            engine.triggerCollectAndFinishForTesting()
            engine.triggerCollectAndFinishForTesting()

            for _ in 0..<100 where engine.currentStepIndexForTesting == 0 {
                await Task.yield()
            }
            try? await Task.sleep(nanoseconds: 50_000_000)

            #expect(engine.currentStepIndexForTesting == 1)
            engine.teardown()
        }
    }

    @Test func publicTeardownResumesActiveContinuationWithCancelled() async {
        await CampusSingleFlightTests.EphemeralWebSyncGateTestLock.withLock {
            let engine = EphemeralWebSyncEngine(presentsWindow: false)
            let req = EphemeralWebSyncRequest(title: "Test", startURL: URL(string: "about:blank")!, timeout: 60)

            let task = Task { try await engine.run(request: req) }
            for _ in 0..<100 where !engine.isActive { await Task.yield() }

            engine.teardown()

            await #expect(throws: EphemeralWebSyncError.cancelled) {
                _ = try await task.value
            }
            #expect(!engine.isActive)
            #expect(!EphemeralWebSyncEngine.isAnySessionActive)
        }
    }

    @Test func popupPolicyRejectsAboutBlankAndHonorsPerCampusTotalTimeout() {
        let allowed: Set<String> = ["sso.ui.ac.id", "slcm.ui.ac.id"]
        #expect(EphemeralWebSyncEngine.resolvePopupNavigationPolicy(url: URL(string: "about:blank")!, allowedHosts: allowed) == .cancel)
        #expect(EphemeralWebSyncEngine.resolvePopupNavigationPolicy(url: URL(string: "about:srcdoc")!, allowedHosts: allowed) == .cancel)
        #expect(EphemeralWebSyncEngine.resolvePopupNavigationPolicy(url: URL(string: "https://sso.ui.ac.id/cas/login")!, allowedHosts: allowed) == .allow)
        #expect(EphemeralWebSyncEngine.effectiveSequenceDeadline(seconds: 360) == 360)
        #expect(EphemeralWebSyncEngine.effectiveSequenceDeadline(seconds: 900) == 900)
    }

    // MARK: - B-03 & B-07: UGM Auto-Continue & ITB Allowlists

    @Test func ssoAutoContinueSupportsSimasterRootAndFiltersHelpLinks() {
        let script = UnifiedCampusSSOSyncService.ssoAutoContinueScript(portalHosts: ["simaster.ugm.ac.id"])
        #expect(script.contains("/ugmfw/signin_simaster/signin_proses"))
        #expect(script.contains("path === '/'"))
        #expect(script.contains("lupa"))
        #expect(script.contains("forgot"))
        #expect(script.contains("bantuan"))
    }

    @Test func itbAllowlistsIncludeEntraMFAHostsAndTeamsSubstrate() {
        let plan = UnifiedCampusSSOSyncService.buildPlan(options: UnifiedCampusSyncOptions(campus: .itb, includeITBTeams: true))
        let hosts = plan.sequenceRequest.allowedHosts
        for host in ["login.microsoft.com", "account.live.com", "sts.itb.ac.id", "login.microsoftonline.com"] {
            #expect(EphemeralWebSyncEngine.isHostAllowed(host, allowedDomains: hosts), "\(host)")
            #expect(EphemeralWebSyncEngine.isHostAllowed(host, allowedDomains: SixITBScheduleProvider.makeSignInRequest().allowedHosts))
            #expect(EphemeralWebSyncEngine.isHostAllowed(host, allowedDomains: EdunexITBProvider.makeSignInRequest().allowedHosts))
            #expect(EphemeralWebSyncEngine.isHostAllowed(host, allowedDomains: TeamsAssignmentsProvider.makeSyncRequest().allowedHosts))
        }
        #expect(TeamsAssignmentsProvider.makeSyncRequest().completionHostSuffixes.contains("substrate.office.com"))
        #expect(SlcmUIProvider.makeSyncRequest().allowedHosts == UnifiedCampusSSOSyncService.uiSSOHosts)
    }

    // MARK: - B-04: Zero Sync Keychain Reads on MainActor Post-Init

    @Test func postInitFetchAndExtrasReadKeychainOffMainThread() async {
        let tokenSpy = MainThreadGuardTokenStore(nil)
        let moodle = SceleUIProvider(
            tokenStore: tokenSpy,
            cache: LMSOfflineCache(directoryURL: auditTempDir("moodle")),
            credentialRestore: .background
        )
        await moodle.waitForCredentialRestore()
        _ = try? await moodle.fetchDeadlines()
        _ = await moodle.fetchCampusExtrasWithToken(since: nil)
        #expect(tokenSpy.loads >= 2)
        #expect(tokenSpy.mainThreadLoads == 0)

        let emasSpy = MainThreadGuardScheduleStore(nil)
        let emas = Emas3UIProvider(
            credentialStore: emasSpy,
            cache: Emas3OfflineCache(directoryURL: auditTempDir("emas")),
            credentialRestore: .background
        )
        await emas.waitForCredentialRestore()
        _ = try? await emas.fetchDeadlines()
        _ = await emas.fetchCampusExtrasWithToken(since: nil)
        #expect(emasSpy.loads >= 2)
        #expect(emasSpy.mainThreadLoads == 0)

        let edunexSpy = MainThreadGuardScheduleStore(nil)
        let edunex = EdunexITBProvider(
            campus: .itb,
            credentialStore: edunexSpy,
            cache: ITBLMSOfflineCache(directoryURL: auditTempDir("edunex")),
            credentialRestore: .background
        )
        await edunex.waitForCredentialRestore()
        _ = try? await edunex.fetchDeadlines()
        #expect(edunexSpy.loads >= 1)
        #expect(edunexSpy.mainThreadLoads == 0)
    }

    // MARK: - C4-02 & C4-08: SIX Redirect Blocker + 429 Backoff

    @Test func sixRedirectDelegateBlocksPrivateAndLoginTargets() {
        #expect(SixRedirectBlockerDelegate.shouldBlockRedirect(to: URL(string: "https://six.itb.ac.id/datainduk/controlpanel/ktm")!))
        #expect(SixRedirectBlockerDelegate.shouldBlockRedirect(to: URL(string: "https://six.itb.ac.id/login/MS365")!))
        #expect(SixRedirectBlockerDelegate.shouldBlockRedirect(to: URL(string: "https://login.microsoftonline.com/common/oauth2")!))
        #expect(!SixRedirectBlockerDelegate.shouldBlockRedirect(to: URL(string: "https://six.itb.ac.id/home")!))
    }

    @Test func sixRetriesOn429BackoffAndSucceeds() async throws {
        let transport = ScriptedHTTPTransport { request, idx in
            let url = request.url!
            if idx == 0 {
                let resp = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "1"])!
                return (Data(), resp)
            }
            let html: String
            if url.path == "/home" {
                html = #"<a href="/logout">Logout</a><a href="/app/mahasiswa:13522001/statusmhs">Status</a>"#
            } else if url.path.contains("statusmhs") {
                html = #"<a href="/logout">Logout</a><span>Semester 1-2026/2027</span><a href="/kelas/jadwal/mahasiswa/999">Jadwal</a>"#
            } else {
                html = #"<a href="/logout">Logout</a><table><tr><td></td><td></td><td></td><td></td><td></td></tr></table>"#
            }
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(html.utf8), resp)
        }

        let six = SixITBScheduleProvider(
            campus: .itb,
            credentialStore: MainThreadGuardScheduleStore(nil),
            cache: ScheduleOfflineCache(directoryURL: auditTempDir("six-429")),
            transport: transport,
            credentialRestore: .immediate,
            politeDelayNanoseconds: 0,
            rateLimitBaseBackoffNanoseconds: 0
        )

        _ = try await six.applyCapturedSessionCookie("valid_cookie_123")
        #expect(transport.callCount == 4) // 429 + retry /home + /statusmhs + /jadwal
    }

    // MARK: - C4-04: RPS Size Cap + Off-Main Loading

    @Test func rpsLoaderEnforcesFileSizeLimitOffMain() async throws {
        let dir = auditTempDir("rps")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("syllabus.txt")
        let content = "Minggu 1: Pengantar Sistem Operasi\nMinggu 2: Proses dan Thread\n"
        try content.write(to: file, atomically: true, encoding: .utf8)

        let plan = try await RPSDocumentLoader.loadPlanAsync(fromFile: file, maxBytes: 1024)
        #expect(plan.entryCount == 2)

        await #expect(throws: RPSDocumentError.fileTooLarge(maxBytes: 10)) {
            _ = try await RPSDocumentLoader.loadPlanAsync(fromFile: file, maxBytes: 10)
        }
    }

    // MARK: - C4-06, C4-07, C4-08: Hub Isolation, Matching, Safe URL, Badges, Quizzes

    @Test func nonFasilkomHubIsolatesSceleAndFiltersHiddenGradesAndResetsFreshTracker() {
        let defaults = auditIsolatedDefaults()
        let hub = CampusHubStore(
            campus: .ui,
            uiFacultyMode: .nonFasilkom,
            customizationDirectory: auditTempDir("hub-cust"),
            extrasCache: CampusExtrasOfflineCache(directoryURL: auditTempDir("hub-extras")),
            sibangkuCache: SibangkuOfflineCache(directoryURL: auditTempDir("hub-sib")),
            freshTracker: CampusFreshTracker(defaults: defaults)
        )

        let sceleCourse = CampusCourseRef(id: 1, shortName: "CSGE601", fullName: "Basis Data")
        let emasCourse = CampusCourseRef(id: 2, shortName: "UIGE601", fullName: "MPK Terintegrasi")

        hub.ingest(CampusExtrasSnapshot(
            source: .scele,
            courses: [sceleCourse],
            grades: [CampusGradeItem(id: "g-scele", source: .scele, course: sceleCourse, name: "Lab 1", value: "90", max: 100)]
        ))
        hub.ingest(CampusExtrasSnapshot(
            source: .emas3,
            courses: [emasCourse],
            grades: [CampusGradeItem(id: "g-emas", source: .emas3, course: emasCourse, name: "Esai 1", value: "88", max: 100)]
        ))

        // SCELE must not leak into Non-Fasilkom
        #expect(hub.grades.map(\.id) == ["g-emas"])

        // Hidden course must be filtered out of Grades
        hub.customization.setHidden(code: emasCourse.shortName, name: emasCourse.fullName, hidden: true)
        #expect(hub.grades.isEmpty)
        #expect(hub.gradesByCourse.isEmpty)

        // Fresh tracker resets on clearSyncedData
        hub.setUIFacultyMode(.fasilkom)
        let now = Date()
        let seat = SibangkuExamSeat(title: "Basis Data A", course: "Basis Data", seat: "12", room: "2301", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200), isTimed: true)
        let snap = SibangkuSnapshot(seats: [seat], checkedAt: now)
        hub.ingestSibangku(snap)
        #expect(hub.isExamsFresh)
        hub.markExamsSeen()
        #expect(!hub.isExamsFresh)
        hub.clearSyncedData()
        hub.ingestSibangku(snap)
        #expect(hub.isExamsFresh)
    }

    @Test func renameTAAndRPSMatchSibangkuAndManualClassesWithoutCode() {
        let hub = CampusHubStore(
            campus: .ui,
            customizationDirectory: auditTempDir("match-cust"),
            extrasCache: CampusExtrasOfflineCache(directoryURL: auditTempDir("match-extras")),
            sibangkuCache: SibangkuOfflineCache(directoryURL: auditTempDir("match-sib")),
            freshTracker: CampusFreshTracker(defaults: auditIsolatedDefaults())
        )

        hub.customization.rename(code: "CSGE602040", name: "Basis Data", to: "Basdat")
        hub.customization.setTA(code: "CSGE602040", name: "Basis Data", isTA: true)
        let rps = CourseRPSPlan(sourceName: "rps.pdf", topicsByWeek: [1: "ER Model", 2: "Relational Algebra"])
        hub.customization.setRPSPlan(rps, code: "CSGE602040", name: "Basis Data")

        // SIBANGKU / manual class has empty courseCode
        #expect(hub.displayName(code: "", name: "Basis Data") == "Basdat")
        #expect(hub.customization.isTA(code: "", name: "Basis Data"))
        #expect(hub.rpsPlan(code: "", name: "Basis Data") == rps)

        let seat = SibangkuExamSeat(title: "Basis Data A", course: "Basis Data", seat: "5", room: "A101", start: Date(), end: Date().addingTimeInterval(3600), isTimed: true)
        #expect(hub.examTopics(for: seat, kind: .midterm) == ["ER Model", "Relational Algebra"])
    }

    @Test func safeURLValidationAndDueBadgeCountWithQuizzes() {
        #expect(CampusSafeURL.isAllowed(URL(string: "https://scele.cs.ui.ac.id/mod/assign/view.php?id=1")))
        #expect(CampusSafeURL.isAllowed(URL(string: "http://emas3.ui.ac.id")))
        #expect(!CampusSafeURL.isAllowed(URL(string: "file:///etc/passwd")))
        #expect(!CampusSafeURL.isAllowed(URL(string: "javascript:alert(1)")))
        #expect(!CampusSafeURL.isAllowed(URL(string: "mailto:test@ui.ac.id")))
        #expect(!CampusSafeURL.isAllowed(nil))

        let now = Date()
        let quizToday = AcademicDeadline(
            id: "quiz-1",
            campus: .ui,
            courseCode: "CSGE601",
            courseName: "Basis Data",
            title: "Kuis 1 SQL",
            dueDate: now.addingTimeInterval(1800),
            submissionStatus: .notSubmitted,
            sourceURL: URL(string: "https://scele.cs.ui.ac.id/mod/quiz/view.php?id=55")
        )
        let assignToday = AcademicDeadline(
            id: "assign-1",
            campus: .ui,
            courseCode: "CSGE601",
            courseName: "Basis Data",
            title: "Tugas 1",
            dueDate: now.addingTimeInterval(3600),
            submissionStatus: .notSubmitted,
            sourceURL: nil
        )
        let board = CampusDueSections.build([quizToday, assignToday], now: now)
        #expect(board.assessments.count == 1)
        #expect(board.urgentBadgeCount(now: now) == 2)
    }

    @Test func moodleRESTClientFetchesAndMergesQuizzes() async throws {
        let now = Date()
        let closeEpoch = Int(now.addingTimeInterval(7200).timeIntervalSince1970)
        let transport = ScriptedHTTPTransport { request, _ in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            let payload: String
            if body.contains("core_course_get_enrolled_courses") {
                payload = #"{"courses":[{"id":10,"shortname":"CSGE601","fullname":"Basis Data"}]}"#
            } else if body.contains("mod_quiz_get_quizzes_by_courses") {
                payload = #"{"quizzes":[{"id":77,"coursemodule":501,"course":10,"name":"Kuis 2","timeclose":\#(closeEpoch)}]}"#
            } else if body.contains("core_calendar_get_action_events") {
                payload = #"{"events":[]}"#
            } else if body.contains("mod_assign_get_assignments") {
                payload = #"{"courses":[]}"#
            } else {
                payload = #"{}"#
            }
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(payload.utf8), resp)
        }

        let client = MoodleRESTClient(
            baseURL: URL(string: "https://scele.cs.ui.ac.id")!,
            campus: .ui,
            transport: transport
        )
        let deadlines = try await client.fetchAllDeadlines(token: "tok", userId: 1, now: now)
        #expect(deadlines.count == 1)
        #expect(deadlines[0].id == "quiz-77")
        #expect(deadlines[0].title == "Kuis 2")
        #expect(deadlines[0].sourceURL?.absoluteString == "https://scele.cs.ui.ac.id/mod/quiz/view.php?id=501")
    }
}
