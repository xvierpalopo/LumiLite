import Foundation
import Testing
@testable import LumiLiteCore

private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("campus-parity-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func jsonData(_ object: Any) -> Data {
    try! JSONSerialization.data(withJSONObject: object)
}

private var jakartaCalendar: Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Jakarta")!
    return cal
}

private final class StubSequenceEngine: EphemeralWebSequenceRunning {
    var lastSequence: EphemeralWebSequenceRequest?
    var outcomes: [EphemeralWebStepOutcome] = []
    var singleResult: EphemeralWebSyncResult?
    var cancelCount = 0
    var isActive: Bool { false }

    func run(request: EphemeralWebSyncRequest) async throws -> EphemeralWebSyncResult {
        guard let singleResult else { throw EphemeralWebSyncError.missingExpectedData("none") }
        return singleResult
    }

    func runSequence(_ sequence: EphemeralWebSequenceRequest) async throws -> EphemeralWebSequenceResult {
        lastSequence = sequence
        return EphemeralWebSequenceResult(stepOutcomes: outcomes)
    }

    func cancel() { cancelCount += 1 }
}

private func result(_ payloads: [String: String], html: String? = nil) -> EphemeralWebSyncResult {
    EphemeralWebSyncResult(finalURL: nil, lastHTTPStatusCode: 200, interceptedPayloads: payloads, cookies: [], localStorageValue: nil, pageHTML: html)
}

// MARK: - SIBANGKU gating

@Suite("SIBANGKU gating")
@MainActor
struct SibangkuGatingTests {
    @Test func onlyFasilkomUISeesSibangku() {
        #expect(CampusExamsGate.isSibangkuAvailable(campus: .ui, uiFacultyMode: .fasilkom))
        #expect(!CampusExamsGate.isSibangkuAvailable(campus: .ui, uiFacultyMode: .nonFasilkom))
        #expect(!CampusExamsGate.isSibangkuAvailable(campus: .ugm, uiFacultyMode: .fasilkom))
        #expect(!CampusExamsGate.isSibangkuAvailable(campus: .itb, uiFacultyMode: .fasilkom))
    }

    @Test func unifiedPlanAddsSibangkuOnlyForFasilkom() {
        let fasilkom = UnifiedCampusSSOSyncService.buildPlan(options: .init(campus: .ui, uiFacultyMode: .fasilkom, includeSIBANGKU: true))
        #expect(fasilkom.stepIDs == [.slcmSchedule, .sceleLMS, .sibangkuExams])
        #expect(fasilkom.sequenceRequest.allowedHosts.contains("ujian.cs.ui.ac.id"))

        let other = UnifiedCampusSSOSyncService.buildPlan(options: .init(campus: .ui, uiFacultyMode: .nonFasilkom, includeUIEmas3: true, includeSIBANGKU: true))
        #expect(!other.stepIDs.contains(.sibangkuExams))
        #expect(!other.sequenceRequest.allowedHosts.contains("ujian.cs.ui.ac.id"))

        let ugm = UnifiedCampusSSOSyncService.buildPlan(options: .init(campus: .ugm, includeSIBANGKU: true))
        #expect(!ugm.stepIDs.contains(.sibangkuExams))
        let itb = UnifiedCampusSSOSyncService.buildPlan(options: .init(campus: .itb, includeSIBANGKU: true))
        #expect(!itb.stepIDs.contains(.sibangkuExams))

        // Default (flag off) keeps the existing plan untouched.
        let legacy = UnifiedCampusSSOSyncService.buildPlan(options: .init(campus: .ui, uiFacultyMode: .fasilkom))
        #expect(legacy.stepIDs == [.slcmSchedule, .sceleLMS])
    }

    @MainActor
    @Test func hubIgnoresSibangkuOutsideUI() {
        let dir = tempDir()
        let hub = CampusHubStore(campus: .ugm, customizationDirectory: dir, extrasCache: CampusExtrasOfflineCache(directoryURL: dir), sibangkuCache: SibangkuOfflineCache(directoryURL: dir))
        hub.ingestSibangku(SibangkuSnapshot(seats: [], checkedAt: Date()))
        #expect(hub.sibangku == nil)
        #expect(!hub.supportsLMSExtras == false)
        let itb = CampusHubStore(campus: .itb, customizationDirectory: dir, extrasCache: CampusExtrasOfflineCache(directoryURL: dir), sibangkuCache: SibangkuOfflineCache(directoryURL: dir))
        #expect(!itb.supportsLMSExtras)
    }
}

// MARK: - SIBANGKU parser

@Suite("SIBANGKU parser")
struct SibangkuParserTests {
    let cards: [String: Any] = [
        "cards": [
            [
                "title": "Basis Data A",
                "fields": [["Tanggal", "Senin, 12 Okt 2026"], ["Waktu", "13.00 - 15.30"], ["Ruang", "A2.07 - Gedung Baru"], ["No. Bangku", "21"]],
                "map": "/ruangan/12"
            ],
            [
                "title": "Sistem Operasi",
                "fields": [["Tanggal", "9 Oct 2026"], ["Ruang", "Lab 1101"], ["Kursi", "5"]],
                "map": "https://evil.example/x"
            ],
            ["title": "No date", "fields": [["Ruang", "X"]]]
        ]
    ]

    @Test func parsesCardsLikeLumi() throws {
        let cal = jakartaCalendar
        let snap = try SibangkuParser.parse(json: jsonData(cards), checkedAt: Date(timeIntervalSince1970: 0), calendar: cal)
        #expect(snap.seats.count == 2)
        let first = snap.seats[0]
        #expect(first.title == "Sistem Operasi")
        #expect(first.isTimed == false)
        #expect(first.seat == "5")
        #expect(first.seatMapURL == nil)

        let db = snap.seats[1]
        #expect(db.course == "Basis Data")
        #expect(db.classLabel == "A")
        #expect(db.room == "A2.07")
        #expect(db.building == "Gedung Baru")
        #expect(db.seat == "21")
        #expect(db.isTimed)
        #expect(db.seatMapURL?.absoluteString == "https://ujian.cs.ui.ac.id/ruangan/12")
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: db.start)
        #expect(comps.year == 2026 && comps.month == 10 && comps.day == 12 && comps.hour == 13 && comps.minute == 0)
        #expect(db.end.timeIntervalSince(db.start) == 150 * 60)
    }

    @Test func emptyCardsMeansSeatsNotOut() throws {
        let snap = try SibangkuParser.parse(json: jsonData(["cards": []]))
        #expect(snap.seats.isEmpty)
        #expect(throws: (any Error).self) { try SibangkuParser.parse(json: Data("nope".utf8)) }
    }

    @Test func dateAndTimeHelpers() {
        let cal = jakartaCalendar
        #expect(SibangkuParser.parseDate("31 Feb 2026", calendar: cal) == nil)
        #expect(SibangkuParser.parseDate("05-Des-26", calendar: cal) != nil)
        #expect(SibangkuParser.parseTimes("08:00")! == (480, 480))
        #expect(SibangkuParser.parseTimes("10.00 - 09.00")! == (600, 600))
        #expect(SibangkuParser.parseTimes("tba") == nil)
    }

    @Test func periodKindAndExpiry() throws {
        let cal = jakartaCalendar
        let snap = try SibangkuParser.parse(json: jsonData(cards), calendar: cal)
        let during = cal.date(from: DateComponents(year: 2026, month: 10, day: 10))!
        let period = SibangkuParser.period(seats: snap.seats, now: during, calendar: cal)
        #expect(period?.kind == .midterm)
        #expect(period?.key == "midterm:2026-10")
        let after = cal.date(from: DateComponents(year: 2026, month: 10, day: 14))!
        #expect(SibangkuParser.period(seats: snap.seats, now: after, calendar: cal) == nil)
        // termStart says week 16 -> finals even in October.
        let termStart = cal.date(byAdding: .day, value: -16 * 7, to: snap.seats[0].start)!
        #expect(SibangkuParser.period(seats: snap.seats, now: during, termStart: termStart, calendar: cal)?.kind == .final)

        let next = SibangkuParser.nextSeat(snap.seats, now: during)
        #expect(next?.title == "Basis Data A")
        #expect(SibangkuParser.groupByDay(snap.seats, calendar: cal).count == 2)
    }

    @Test func captureScriptIsHostGuardedAndPostsCards() {
        let js = SibangkuSync.makeCaptureScript()
        #expect(js.contains("['ujian.cs.ui.ac.id']"))
        #expect(js.contains(SibangkuParser.payloadKey))
        #expect(js.contains("/jadwal/"))
        #expect(!js.contains("password"))
        let request = SibangkuSync.makeStandaloneRequest()
        #expect(request.requiredPayloadKeys == [SibangkuParser.payloadKey])
        #expect(request.allowedHosts.contains("sso.ui.ac.id"))
    }

    @MainActor
    @Test func unifiedSyncCarriesSibangkuAndExtras() async throws {
        let engine = StubSequenceEngine()
        let seats = String(data: jsonData(cards), encoding: .utf8)!
        let extras = String(data: jsonData([CampusExtrasParser.ajaxBundleRootKey: ["userid": 7]]), encoding: .utf8)!
        engine.outcomes = [
            EphemeralWebStepOutcome(stepID: "ui-slcm", result: nil, errorMessage: "skip"),
            EphemeralWebStepOutcome(stepID: "ui-scele", result: result([CampusExtrasParser.ajaxPayloadKey: extras])),
            EphemeralWebStepOutcome(stepID: "ui-sibangku", result: result([SibangkuParser.payloadKey: seats]))
        ]
        let dir = tempDir()
        let service = UnifiedCampusSSOSyncService(
            sequenceEngine: engine,
            scheduleCache: ScheduleOfflineCache(directoryURL: dir),
            lmsCache: LMSOfflineCache(directoryURL: dir),
            emas3Cache: Emas3OfflineCache(directoryURL: dir),
            itbCache: ITBLMSOfflineCache(directoryURL: dir)
        )
        let report = try await service.sync(options: .init(campus: .ui, uiFacultyMode: .fasilkom, includeSIBANGKU: true))
        #expect(report.sibangkuSnapshot?.seats.count == 2)
        #expect(report.completedStepIDs.contains(.sibangkuExams))
        #expect(report.campusExtrasPayloads[.scele] == extras)

        let hub = CampusHubStore(campus: .ui, customizationDirectory: dir, extrasCache: CampusExtrasOfflineCache(directoryURL: dir), sibangkuCache: SibangkuOfflineCache(directoryURL: dir))
        hub.ingest(report: report)
        #expect(hub.sibangku?.seats.count == 2)
        let reloaded = CampusHubStore(campus: .ui, customizationDirectory: dir, extrasCache: CampusExtrasOfflineCache(directoryURL: dir), sibangkuCache: SibangkuOfflineCache(directoryURL: dir))
        #expect(reloaded.sibangku?.seats.count == 2)
    }

    @MainActor
    @Test func standaloneRefreshCancelsEngineAfterRun() async {
        let engine = StubSequenceEngine()
        engine.singleResult = result([SibangkuParser.payloadKey: "{\"cards\":[]}"])
        let dir = tempDir()
        let hub = CampusHubStore(campus: .ui, customizationDirectory: dir, extrasCache: CampusExtrasOfflineCache(directoryURL: dir), sibangkuCache: SibangkuOfflineCache(directoryURL: dir))
        await hub.refreshSibangku(engine: engine)
        #expect(engine.cancelCount == 1)
        #expect(hub.sibangku?.seats.isEmpty == true)
        #expect(hub.sibangkuState == .idle)

        engine.singleResult = result([:])
        await hub.refreshSibangku(engine: engine)
        #expect(hub.sibangkuState == .needsSignIn)
        #expect(engine.cancelCount == 2)
    }
}

// MARK: - Inbox / Grades / Forum parsing & cache

@Suite("Campus LMS extras")
struct CampusExtrasTests {
    let course = CampusCourseRef(id: 42, shortName: "CSGE602022", fullName: "Basis Data")

    @Test func notificationsParse() throws {
        let data = jsonData(["notifications": [
            ["id": 1, "subject": "<b>New grade</b>", "smallmessage": "Tugas 1 dinilai", "timecreated": 1_700_000_000, "read": false, "contexturl": "https://scele.cs.ui.ac.id/mod/assign/view.php?id=9"],
            ["id": 2, "subject": "", "fullmessage": "Forum post", "timecreated": 1_700_000_500, "read": true]
        ], "unreadcount": 1])
        let items = try CampusExtrasParser.parseNotifications(data, source: .scele)
        #expect(items.count == 2)
        #expect(items[0].id == "scele:notif:2")
        #expect(items[0].subject == "Forum post")
        #expect(items[0].url == CampusExtrasSource.scele.notificationsURL)
        #expect(items[1].subject == "New grade")
        #expect(items[1].isReadOnServer == false)
    }

    @Test func moodleExceptionThrows() {
        let data = jsonData(["exception": "webservice_access_exception", "errorcode": "accessexception", "message": "Access control exception"])
        #expect(throws: (any Error).self) { try CampusExtrasParser.parseNotifications(data, source: .scele) }
    }

    @Test func gradeItemsFilterLikeLumi() throws {
        let data = jsonData(["usergrades": [["gradeitems": [
            ["id": 1, "itemtype": "mod", "itemname": "Tugas 1", "graderaw": 85, "gradeformatted": "85.00", "grademax": 100, "percentageformatted": "85.00 %", "weightformatted": "20.00 %", "rangeformatted": "0–100", "feedback": "<p>Bagus</p>", "gradedategraded": 1_700_000_000, "itemmodule": "assign", "cmid": 77],
            ["id": 2, "itemtype": "mod", "itemname": "Hidden", "graderaw": 50, "gradeformatted": "50", "gradeishidden": true],
            ["id": 3, "itemtype": "mod", "itemname": "Ungraded", "graderaw": NSNull(), "gradeformatted": "-"],
            ["id": 4, "itemtype": "category", "itemname": "Cat", "graderaw": 1, "gradeformatted": "1"],
            ["id": 5, "itemtype": "course", "graderaw": 80, "gradeformatted": "A-", "grademax": 100]
        ]]]])
        let items = try CampusExtrasParser.parseGradeItems(data, course: course, source: .scele)
        #expect(items.count == 2)
        let task = items[0]
        #expect(task.value == "85")
        #expect(task.displayValue == "85 / 100")
        #expect(task.weight == "20.00 %")
        #expect(task.feedback == "Bagus")
        #expect(task.url?.absoluteString == "https://scele.cs.ui.ac.id/mod/assign/view.php?id=77")
        #expect(items[1].isCourseTotal)
        #expect(items[1].displayValue == "A-")
    }

    @Test func forumDiscussionsSkipOldAndOwnPosts() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let forums = try CampusExtrasParser.parseForums(jsonData([
            ["id": 10, "course": 42, "name": "Pengumuman", "type": "news"],
            ["id": 11, "course": 42, "name": "Diskusi", "type": "general", "duedate": 0]
        ]))
        #expect(forums.count == 2 && forums[0].isNews)
        let discussions = jsonData(["discussions": [
            ["discussion": 100, "name": "UTS dimajukan", "message": "<p>Halo</p>", "userid": 3, "userfullname": "Dosen", "created": 1_699_990_000, "numreplies": 2],
            ["discussion": 101, "name": "Mine", "userid": 7, "created": 1_699_990_000],
            ["discussion": 102, "name": "Old", "userid": 3, "created": 1_600_000_000]
        ]])
        let posts = try CampusExtrasParser.parseDiscussions(discussions, forum: forums[0], course: course, source: .scele, userID: 7, now: now)
        #expect(posts.count == 1)
        #expect(posts[0].isAnnouncement)
        #expect(posts[0].message == "Halo")
        #expect(posts[0].url?.absoluteString == "https://scele.cs.ui.ac.id/mod/forum/discuss.php?d=100")
    }

    @Test func updatesSinceIgnoresGradingNoise() throws {
        let data = jsonData(["instances": [
            ["contextlevel": "module", "id": 5, "updates": [["name": "configuration"]]],
            ["contextlevel": "module", "id": 6, "updates": [["name": "grades"]]],
            ["contextlevel": "course", "id": 42, "updates": [["name": "configuration"]]]
        ]])
        let fresh = try CampusExtrasParser.parseUpdatesSince(data, course: course, source: .scele)
        #expect(fresh?.moduleIDs == [5])
        let none = try CampusExtrasParser.parseUpdatesSince(jsonData(["instances": []]), course: course, source: .scele)
        #expect(none == nil)
    }

    @Test func taRoleDetection() {
        #expect(TARoleDetector.isTeaching(roleShortNames: ["student", "teacher"]))
        #expect(TARoleDetector.isTeaching(roleShortNames: ["asisten"]))
        #expect(TARoleDetector.isTeaching(roleShortNames: ["ta"]))
        #expect(TARoleDetector.isTeaching(roleShortNames: ["guest"]))
        #expect(!TARoleDetector.isTeaching(roleShortNames: ["student"]))
        #expect(!TARoleDetector.isTeaching(roleShortNames: []))
    }

    @Test func ajaxBundleParsesAllSectionsIndependently() throws {
        let bundle: [String: Any] = [CampusExtrasParser.ajaxBundleRootKey: [
            "userid": 7,
            "enrolled": ["courses": [["id": 42, "shortname": "CSGE602022", "fullname": "Basis Data"]]],
            "notifications": ["notifications": [["id": 1, "subject": "Hi", "timecreated": 1, "read": false]]],
            "updates": ["42": ["instances": [["contextlevel": "module", "id": 5, "updates": [["name": "contentfiles"]]]]]],
            "grades": ["42": ["usergrades": [["gradeitems": [["id": 1, "itemtype": "mod", "itemname": "Kuis", "graderaw": 9, "gradeformatted": "9", "grademax": 10]]]]]],
            "forums": NSNull(),
            "discussions": [:],
            "roles": ["42": [["roles": [["shortname": "editingteacher"]]]]]
        ]]
        let snap = try CampusExtrasParser.parseAJAXBundle(jsonData(bundle), source: .scele)
        #expect(snap.courses.count == 1)
        #expect(snap.notifications.count == 1)
        #expect(snap.fresh.first?.count == 1)
        #expect(snap.grades.count == 1)
        #expect(snap.teachingByCourseKey[course.identityKey] == true)
        #expect(snap.unavailableSections == ["forums"])
        #expect(throws: (any Error).self) { try CampusExtrasParser.parseAJAXBundle(jsonData(["x": 1]), source: .scele) }
    }

    @Test func extrasBundleNeverMasksDashboardFallback() {
        // The extras payload sits next to the dashboard payload; it must not decode as deadlines.
        let extras = String(data: jsonData([CampusExtrasParser.ajaxBundleRootKey: ["enrolled": ["courses": []]]]), encoding: .utf8)!
        #expect(throws: (any Error).self) {
            try MoodleDashboardAJAXHelper.parseDashboardCapture(ajaxPayloads: [extras], fallbackHTML: nil, campus: .ui, baseURL: CampusExtrasSource.scele.baseURL)
        }
        let script = MoodleDashboardAJAXHelper.makeDashboardAJAXScript(allowedHosts: ["scele.cs.ui.ac.id"])
        #expect(script.contains("lumiCollectCampusExtras"))
        #expect(script.contains("message_popup_get_popup_notifications"))
        #expect(script.contains("core_user_get_course_user_profiles"))
    }

    @Test func extrasCacheRoundTrip() {
        let dir = tempDir()
        let cache = CampusExtrasOfflineCache(directoryURL: dir)
        let snap = CampusExtrasSnapshot(source: .elok, courses: [course], grades: [CampusGradeItem(id: "g", source: .elok, course: course, name: "Kuis", value: "9", max: 10)], syncedAt: Date(timeIntervalSince1970: 100))
        cache.save(snap)
        #expect(cache.load(for: .elok) == snap)
        cache.clear(for: .elok)
        #expect(cache.load(for: .elok) == nil)
    }

    @MainActor
    @Test func restFetcherCollectsExtrasWithToken() async {
        let transport = ExtrasMockTransport()
        let client = MoodleRESTClient(baseURL: CampusExtrasSource.scele.baseURL, campus: .ui, transport: transport)
        let snap = await client.fetchCampusExtras(token: "t", userID: 7, source: .scele, updatesSince: nil, now: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(snap.courses.count == 1)
        #expect(snap.notifications.count == 1)
        #expect(snap.grades.count == 1)
        #expect(snap.forumPosts.count == 1)
        #expect(snap.teachingByCourseKey["code:csge602022"] == true)
        #expect(snap.unavailableSections.isEmpty)
        #expect(transport.functions.contains("gradereport_user_get_grade_items"))
    }

    @MainActor
    @Test func hubInboxUnreadAndMarkRead() {
        let dir = tempDir()
        let hub = CampusHubStore(campus: .ui, customizationDirectory: dir, extrasCache: CampusExtrasOfflineCache(directoryURL: dir), sibangkuCache: SibangkuOfflineCache(directoryURL: dir))
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        hub.ingest(CampusExtrasSnapshot(
            source: .scele,
            courses: [course],
            notifications: [
                CampusNotification(id: "n1", source: .scele, subject: "A", text: "", createdAt: now, isReadOnServer: false, url: nil),
                CampusNotification(id: "n2", source: .scele, subject: "B", text: "", createdAt: now, isReadOnServer: true, url: nil)
            ],
            fresh: [CampusFreshMaterial(id: "f1", source: .scele, course: course, moduleIDs: [1, 2], url: nil, detectedAt: now)],
            grades: [CampusGradeItem(id: "g1", source: .scele, course: course, name: "T1", value: "90", max: 100, gradedAt: now)],
            syncedAt: now
        ))
        #expect(hub.inboxUnreadCount(now: now) == 3)
        hub.customization.markInboxRead(["n1"])
        #expect(hub.inboxUnreadCount(now: now) == 2)
        hub.markAllInboxRead(now: now)
        #expect(hub.inboxUnreadCount(now: now) == 0)
        #expect(hub.gradesByCourse.first?.items.count == 1)
        #expect(!hub.isExtrasStale(now: now))
        #expect(hub.isExtrasStale(now: now.addingTimeInterval(31 * 60)))

        // Offline cache survives restart.
        let reloaded = CampusHubStore(campus: .ui, customizationDirectory: dir, extrasCache: CampusExtrasOfflineCache(directoryURL: dir), sibangkuCache: SibangkuOfflineCache(directoryURL: dir))
        #expect(reloaded.notifications.count == 2)
        #expect(reloaded.inboxUnreadCount(now: now) == 0)
    }
}

private final class ExtrasMockTransport: URLDataTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _functions: [String] = []
    var functions: [String] { lock.withLock { _functions } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        let fn = body.components(separatedBy: "&").first { $0.hasPrefix("wsfunction=") }?.replacingOccurrences(of: "wsfunction=", with: "") ?? ""
        lock.withLock { _functions.append(fn) }
        let payload: Any
        switch fn {
        case "core_course_get_enrolled_courses_by_timeline_classification":
            payload = ["courses": [["id": 42, "shortname": "CSGE602022", "fullname": "Basis Data"]]]
        case "message_popup_get_popup_notifications":
            payload = ["notifications": [["id": 1, "subject": "Hi", "timecreated": 1, "read": false]]]
        case "core_course_get_updates_since":
            payload = ["instances": []]
        case "gradereport_user_get_grade_items":
            payload = ["usergrades": [["gradeitems": [["id": 1, "itemtype": "mod", "itemname": "Kuis", "graderaw": 9, "gradeformatted": "9", "grademax": 10]]]]]
        case "core_user_get_course_user_profiles":
            payload = [["roles": [["shortname": "teacher"]]]]
        case "mod_forum_get_forums_by_courses":
            payload = [["id": 11, "course": 42, "name": "Diskusi", "type": "general"]]
        case "mod_forum_get_forum_discussions":
            payload = ["discussions": [["discussion": 100, "name": "Q", "userid": 3, "created": 1_699_999_000]]]
        default:
            payload = ["exception": "x", "errorcode": "x", "message": "x"]
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (data, response)
    }
}

// MARK: - Rename, TA isolation, schedule edits

@Suite("Course customization")
struct CourseCustomizationTests {
    func deadline(_ id: String, code: String, name: String, hours: Double, now: Date) -> AcademicDeadline {
        AcademicDeadline(id: id, campus: .ui, courseCode: code, courseName: name, title: "Tugas \(id)", dueDate: now.addingTimeInterval(hours * 3600))
    }

    @MainActor
    @Test func renamePersistsAndResets() {
        let dir = tempDir()
        let store = CampusCourseCustomizationStore(campus: .ui, directoryURL: dir)
        store.rename(code: "CSGE602022", name: "Basis Data", to: "  BasDat  ")
        #expect(store.displayName(code: "CSGE602022", name: "Basis Data") == "BasDat")
        #expect(store.displayName(code: "CSGE602022", name: "Basis Data (A)") == "BasDat")

        let reloaded = CampusCourseCustomizationStore(campus: .ui, directoryURL: dir)
        #expect(reloaded.displayName(code: "CSGE602022", name: "Basis Data") == "BasDat")
        // Name-only rename (SLCM session without code) also applies by name key.
        reloaded.rename(code: "", name: "Sistem Operasi (B)", to: "OS")
        #expect(reloaded.displayName(code: "CSCM602055", name: "Sistem Operasi") == "OS")

        reloaded.resetName(code: "CSGE602022", name: "Basis Data")
        #expect(reloaded.displayName(code: "CSGE602022", name: "Basis Data") == "Basis Data")
        reloaded.rename(code: "", name: "Sistem Operasi", to: "")
        #expect(reloaded.displayName(code: "", name: "Sistem Operasi") == "Sistem Operasi")

        // Each campus keeps its own aliases.
        reloaded.switchCampus(.ugm)
        #expect(reloaded.state.aliases.isEmpty)
    }

    @MainActor
    @Test func taDetectionManualOverrideAndAlertIsolation() {
        let dir = tempDir()
        let store = CampusCourseCustomizationStore(campus: .ui, directoryURL: dir)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let taDue = deadline("ta", code: "CSGE601020", name: "DDP 1", hours: 1, now: now)
        let ownDue = deadline("own", code: "CSGE602022", name: "Basis Data", hours: 40, now: now)

        store.applyDetectedTA([CourseIdentity.key(code: "CSGE601020", name: "DDP 1"): true])
        #expect(store.isTA(code: "CSGE601020", name: "DDP 1"))
        let student = store.state.studentDeadlines([taDue, ownDue])
        #expect(student.map(\.id) == ["own"])
        #expect(store.state.teachingDeadlines([taDue, ownDue]).map(\.id) == ["ta"])

        // Mascot never panics for a TA course: the 1h TA deadline is ignored, the 40h one wins.
        let alert = LMSDeadlineAlertEvaluator.primaryAlert(from: student, now: now, isConnected: true)
        #expect(alert?.tier == .due2d)
        #expect(LMSDeadlineAlertEvaluator.urgentStripDeadline(from: student, now: now) == nil)

        // Manual "not TA" beats detection; manual TA works without detection.
        store.setTA(code: "CSGE601020", name: "DDP 1", isTA: false)
        #expect(!store.isTA(code: "CSGE601020", name: "DDP 1"))
        store.setTA(code: "CSGE602022", name: "Basis Data", isTA: true)
        #expect(store.state.studentDeadlines([taDue, ownDue]).map(\.id) == ["ta"])
        // Back to detected value clears the override.
        store.setTA(code: "CSGE601020", name: "DDP 1", isTA: true)
        #expect(store.state.taOverrides[CourseIdentity.key(code: "CSGE601020", name: "DDP 1")] == nil)

        let reloaded = CampusCourseCustomizationStore(campus: .ui, directoryURL: dir)
        #expect(reloaded.isTA(code: "CSGE602022", name: "Basis Data"))
        #expect(reloaded.isTA(code: "CSGE601020", name: "DDP 1"))
    }

    @MainActor
    @Test func removeFromDueAndHiddenCourses() {
        let store = CampusCourseCustomizationStore(campus: .ui, directoryURL: tempDir())
        let now = Date()
        let a = deadline("a", code: "X1", name: "Alpha", hours: 2, now: now)
        let b = deadline("b", code: "X2", name: "Beta", hours: 2, now: now)
        store.dismissDeadline(id: "a")
        #expect(store.state.studentDeadlines([a, b]).map(\.id) == ["b"])
        store.restoreDeadline(id: "a")
        store.setHidden(code: "X2", name: "Beta", hidden: true)
        #expect(store.state.studentDeadlines([a, b]).map(\.id) == ["a"])
        store.setHidden(code: "X2", name: "Beta", hidden: false)
        #expect(store.state.studentDeadlines([a, b]).count == 2)
    }

    @MainActor
    @Test func scheduleEditsParallelAndManualClasses() {
        let store = CampusCourseCustomizationStore(campus: .ui, directoryURL: tempDir())
        let sessions = [
            ClassSession(id: "s1", campus: .ui, courseName: "Basis Data (A)", weekday: 2, startHour: 8, startMinute: 0, endHour: 9, endMinute: 40),
            ClassSession(id: "s2", campus: .ui, courseName: "Basis Data (B)", weekday: 3, startHour: 10, startMinute: 0, endHour: 11, endMinute: 40),
            ClassSession(id: "s3", campus: .ui, courseName: "Statprob", weekday: 4, startHour: 13, startMinute: 0, endHour: 14, endMinute: 40)
        ]
        let questions = store.state.pendingParallelChoices(sessions)
        #expect(questions.count == 1)
        #expect(questions[0].courseName == "Basis Data")
        #expect(questions[0].sections == ["A", "B"])

        store.chooseParallelClass(courseKey: questions[0].courseKey, section: "B")
        #expect(store.state.effectiveSessions(sessions).map(\.id) == ["s2", "s3"])
        #expect(store.state.pendingParallelChoices(sessions).isEmpty)

        store.hideSession(id: "s3")
        #expect(store.state.effectiveSessions(sessions).map(\.id) == ["s2"])

        #expect(store.addManualClass(courseName: "Kalkulus", weekday: 6, startHour: 10, startMinute: 0, endHour: 9, endMinute: 0) == nil)
        let manual = store.addManualClass(courseName: "Kalkulus", weekday: 6, startHour: 8, startMinute: 0, endHour: 9, endMinute: 40, room: "A1")
        #expect(manual != nil)
        #expect(store.state.effectiveSessions(sessions).map(\.courseName) == ["Basis Data (B)", "Kalkulus"])
        store.hideSession(id: manual!.id)
        #expect(store.state.manualClasses.isEmpty)

        store.resetAll()
        #expect(store.state == CampusCourseCustomizationState())
    }
}

// MARK: - RPS topics

@Suite("Course plan topics")
struct RPSTopicTests {
    @Test func parsesWeekKeywordsAndTables() {
        let text = """
        Rencana Pembelajaran Semester
        Minggu 1: Pengantar Basis Data
        Minggu ke-2 - Model Relasional
        Pertemuan 3
        SQL Dasar
        Week 8: UTS
        """
        let topics = RPSTopicParser.parse(text: text)
        #expect(topics[1] == "Pengantar Basis Data")
        #expect(topics[2] == "Model Relasional")
        #expect(topics[3] == "SQL Dasar")
        #expect(RPSTopicParser.isExamWeek(topics[8] ?? ""))

        let table = "1. Intro to OS\n2) Processes and threads\n"
        #expect(RPSTopicParser.parse(text: table) == [1: "Intro to OS", 2: "Processes and threads"])
        #expect(RPSTopicParser.parse(text: "nothing here").isEmpty)
    }

    @Test func termWeekMathAndGoogleDocsLink() {
        let cal = jakartaCalendar
        let start = cal.date(from: DateComponents(year: 2026, month: 8, day: 24))!
        let now = cal.date(from: DateComponents(year: 2026, month: 9, day: 9))!
        #expect(CampusTermCalendar.currentWeek(termStart: start, now: now, calendar: cal) == 3)
        #expect(CampusTermCalendar.currentWeek(termStart: now, now: start, calendar: cal) == nil)
        let def = CampusTermCalendar.defaultTermStart(now: now, calendar: cal)
        #expect(cal.component(.weekday, from: def) == 2)

        let link = URL(string: "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOp/edit")!
        #expect(RPSDocumentLoader.googleDocsExportURL(link)?.absoluteString == "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOp/export?format=txt")
        #expect(RPSDocumentLoader.googleDocsExportURL(URL(string: "https://evil.com/document/d/1AbCdEfGhIjKlMnOp")!) == nil)
    }

    @Test func textFileProducesPlanAndUnreadableFails() throws {
        let dir = tempDir()
        let file = dir.appendingPathComponent("rps.txt")
        try "Minggu 1: Intro\nMinggu 2: Joins".write(to: file, atomically: true, encoding: .utf8)
        let plan = try RPSDocumentLoader.plan(fromFile: file)
        #expect(plan.entryCount == 2)
        let empty = dir.appendingPathComponent("empty.txt")
        try "no weeks".write(to: empty, atomically: true, encoding: .utf8)
        #expect(throws: RPSDocumentError.noTopics) { try RPSDocumentLoader.plan(fromFile: empty) }
    }

    @MainActor
    @Test func examTopicsAndTopicThisWeekFromPlan() {
        let dir = tempDir()
        let hub = CampusHubStore(campus: .ui, customizationDirectory: dir, extrasCache: CampusExtrasOfflineCache(directoryURL: dir), sibangkuCache: SibangkuOfflineCache(directoryURL: dir))
        let plan = CourseRPSPlan(sourceName: "rps.pdf", topicsByWeek: [1: "Intro", 2: "ER", 8: "UTS", 9: "Indexing"])
        hub.customization.setRPSPlan(plan, forCourseKey: CourseIdentity.key(code: "", name: "Basis Data"))
        let seat = SibangkuExamSeat(title: "Basis Data A", course: "Basis Data", seat: "1", room: "A", start: Date(), end: Date(), isTimed: false)
        #expect(hub.examTopics(for: seat, kind: .midterm) == ["Intro", "ER"])
        #expect(hub.examTopics(for: seat, kind: .final) == ["Indexing"])

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        hub.customization.setTermStart(start)
        #expect(hub.topicThisWeek(code: "", name: "Basis Data (A)", now: start.addingTimeInterval(8 * 86_400)) == "ER")
    }
}

// MARK: - Due board & sub-page visibility

@Suite("Campus Due board")
struct CampusDueBoardTests {
    @Test func bucketsAssessmentsSubmittedAndEmptyStates() {
        let cal = jakartaCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 10))!
        func d(_ id: String, _ hours: Double, title: String = "Tugas", status: AcademicSubmissionStatus = .notSubmitted, url: String? = nil) -> AcademicDeadline {
            AcademicDeadline(id: id, campus: .ui, courseName: "C", title: title, dueDate: now.addingTimeInterval(hours * 3600), submissionStatus: status, sourceURL: url.flatMap(URL.init(string:)))
        }
        let items = [
            d("over", -5), d("today", 3), d("tomorrow", 20), d("week", 72), d("later", 24 * 10),
            d("far", 24 * 20), d("quiz", 5, url: "https://scele.cs.ui.ac.id/mod/quiz/view.php?id=1"),
            d("lab", 30, title: "Praktikum 3"), d("done", 4, status: .submitted)
        ]
        let board = CampusDueSections.build(items, now: now, calendar: cal)
        #expect(board.sections.map(\.bucket) == [.overdue, .today, .tomorrow, .thisWeek, .later])
        #expect(board.assessments.map(\.id) == ["quiz", "lab"])
        #expect(board.submitted.map(\.id) == ["done"])
        #expect(board.emptyState == .none)
        #expect(board.openCount == 7)

        #expect(CampusDueSections.build([d("done", 4, status: .graded)], now: now, calendar: cal).emptyState == .allDone)
        #expect(CampusDueSections.build([], now: now, calendar: cal).emptyState == .nothingDue)
        #expect(CampusDueSections.relative(now.addingTimeInterval(3 * 3600), now: now, isID: false) == "in 3h")
        #expect(CampusDueSections.relative(now.addingTimeInterval(-2 * 86_400), now: now, isID: true) == "2 hari lalu")
    }

    @Test func subPagesPerCampus() {
        #expect(CampusSubPage.visiblePages(campus: .ui, uiFacultyMode: .fasilkom) == [.classes, .due, .exams, .inbox, .grades, .forum])
        #expect(CampusSubPage.visiblePages(campus: .ui, uiFacultyMode: .nonFasilkom) == [.classes, .due, .inbox, .grades, .forum])
        #expect(CampusSubPage.visiblePages(campus: .ugm, uiFacultyMode: .fasilkom) == [.classes, .due, .inbox, .grades, .forum])
        #expect(CampusSubPage.visiblePages(campus: .itb, uiFacultyMode: .fasilkom) == [.classes, .due])
        #expect(CampusSubPage.exams.title(isID: false, examPeriod: .final) == "Finals")
        #expect(CampusSubPage.exams.title(isID: true, examPeriod: .midterm) == "UTS")
        #expect(CampusSubPage(academicSubTab: .schedule) == .classes)
    }
}

@Suite("Course alias resolver")
struct CourseAliasResolverTests {
    @Test func aliasedCopiesKeepIDsAndShowRename() {
        var state = CampusCourseCustomizationState()
        state.aliases[CourseIdentity.key(code: "CSGE601", name: "Basis Data")] = "Basdat"
        state.aliases[CourseIdentity.key(code: "", name: "Kalkulus")] = "Kalkul"
        let d = AcademicDeadline(id: "1", campus: .ui, courseCode: "CSGE601", courseName: "Basis Data", title: "Tugas 1", dueDate: Date())
        let other = AcademicDeadline(id: "2", campus: .ui, courseName: "Fisika", title: "Kuis", dueDate: Date())
        let out = state.aliased([d, other])
        #expect(out[0].id == "1" && out[0].courseName == "Basdat" && out[0].courseCode.isEmpty)
        #expect(out[0].toDeadlineAlertState().course == "Basdat")
        #expect(out[1] == other)
        let s = ClassSession(id: "s", campus: .ui, courseName: "Kalkulus (B)", weekday: 2, startHour: 8, startMinute: 0, endHour: 9, endMinute: 40)
        #expect(state.aliased([s])[0].courseName == "Kalkul")
        #expect(state.aliased([s])[0].id == "s")
    }
}
