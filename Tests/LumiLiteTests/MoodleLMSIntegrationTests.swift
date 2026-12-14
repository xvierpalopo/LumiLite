import Foundation
import Testing
@testable import LumiLiteCore

private final class MockMoodleTransport: URLDataTransport, @unchecked Sendable {
    private let handler: (URLRequest) throws -> (Data, Int)

    init(_ handler: @escaping (URLRequest) throws -> (Data, Int)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, statusCode) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://scele.cs.ui.ac.id")!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
        return (data, response)
    }
}

@Suite("MoodleLMSIntegration & KeychainCache")
@MainActor
struct MoodleLMSIntegrationTests {
    @Test("MoodleRESTClient parses token success and detects SSO-only rejection for UI and UGM")
    func tokenExchangeAndSSOFallback() async throws {
        let successJSON = Data(#"{"token":"tok_abc123","privatetoken":null}"#.utf8)
        let token = try MoodleRESTClient.parseTokenResponse(successJSON, campus: .ui)
        #expect(token == "tok_abc123")

        let ssoRejectedJSON = Data(#"{"error":"You cannot create a token","errorcode":"cannotcreatetoken"}"#.utf8)
        do {
            _ = try MoodleRESTClient.parseTokenResponse(ssoRejectedJSON, campus: .ugm)
            Issue.record("Expected ssoTokenUnsupported error")
        } catch let err as MoodleClientError {
            #expect(err.suggestsSecurityKeyFallback == true)
            #expect(err.localizedDescription.contains("eLOK"))
        }

        let htmlCasRedirect = Data("<html><body>CAS Login sso.ugm.ac.id</body></html>".utf8)
        do {
            _ = try MoodleRESTClient.parseTokenResponse(htmlCasRedirect, campus: .ugm)
            Issue.record("Expected ssoTokenUnsupported for CAS HTML redirect")
        } catch let err as MoodleClientError {
            #expect(err.suggestsSecurityKeyFallback == true)
        }
    }

    @Test("MoodleRESTClient parses site info, courses, action events, assignments, and submission status end-to-end")
    func fullMoodleSyncPipelineUIAndUGM() async throws {
        let now = Date()
        let dueSoon = Int(now.addingTimeInterval(2 * 3600).timeIntervalSince1970)
        let dueTomorrow = Int(now.addingTimeInterval(20 * 3600).timeIntervalSince1970)
        let dueSubmitted = Int(now.addingTimeInterval(5 * 3600).timeIntervalSince1970)

        let transport = MockMoodleTransport { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            if request.url?.path.hasSuffix("login/token.php") == true {
                return (Data(#"{"token":"mock_tok_ugm"}"#.utf8), 200)
            }
            if body.contains("core_webservice_get_site_info") {
                return (Data(#"{"userid":42,"username":"evans.ugm","fullname":"Evans Kano","firstname":"Evans","sitename":"eLOK UGM"}"#.utf8), 200)
            }
            if body.contains("core_course_get_enrolled_courses_by_timeline_classification") {
                // Force fallback to core_enrol_get_users_courses
                return (Data(#"{"courses":[]}"#.utf8), 200)
            }
            if body.contains("core_enrol_get_users_courses") {
                return (Data(#"[{"id":101,"shortname":"MII-2201","fullname":"Basis Data"},{"id":102,"shortname":"MII-2202","fullname":"Sistem Operasi"}]"#.utf8), 200)
            }
            if body.contains("core_calendar_get_action_events_by_timesort") {
                let json = """
                {
                  "events": [
                    {
                      "id": 9001,
                      "instance": 501,
                      "modulename": "assign",
                      "name": "Tugas ERD",
                      "timesort": \(dueSoon),
                      "course": {"id": 101, "shortname": "MII-2201", "fullname": "Basis Data"},
                      "action": {"url": "https://elok.ugm.ac.id/mod/assign/view.php?id=7001"}
                    },
                    {
                      "id": 9002,
                      "instance": 601,
                      "modulename": "quiz",
                      "name": "Kuis SQL",
                      "timesort": \(dueTomorrow),
                      "course": {"id": 101, "shortname": "MII-2201", "fullname": "Basis Data"},
                      "action": {"url": "https://elok.ugm.ac.id/mod/quiz/view.php?id=7002"}
                    }
                  ],
                  "lastid": 9002
                }
                """
                return (Data(json.utf8), 200)
            }
            if body.contains("mod_assign_get_assignments") {
                let json = """
                {
                  "courses": [
                    {
                      "id": 101,
                      "shortname": "MII-2201",
                      "fullname": "Basis Data",
                      "assignments": [
                        {"id": 501, "cmid": 7001, "name": "Tugas ERD", "duedate": \(dueSoon)},
                        {"id": 502, "cmid": 7003, "name": "Lab Normalisasi", "duedate": \(dueSubmitted)}
                      ]
                    }
                  ]
                }
                """
                return (Data(json.utf8), 200)
            }
            if body.contains("mod_assign_get_submission_status") {
                if body.contains("assignid=501") {
                    return (Data(#"{"lastattempt":{"submission":{"status":"draft"},"gradingstatus":"notgraded"}}"#.utf8), 200)
                }
                if body.contains("assignid=502") {
                    return (Data(#"{"lastattempt":{"submission":{"status":"submitted"},"gradingstatus":"graded"}}"#.utf8), 200)
                }
            }
            return (Data("{}".utf8), 200)
        }

        let tokenStore = InMemoryLMSTokenStore()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-lms-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let cache = LMSOfflineCache(directoryURL: tempDir)

        let provider = ElokUGMProvider(tokenStore: tokenStore, cache: cache, transport: transport)
        try await provider.connectWithCredentials(username: "evans.ugm", password: "secret")

        #expect(provider.isConnected == true)
        #expect(provider.accountFullName == "Evans Kano")
        // Assign 501 should be deduplicated between action events & mod_assign_get_assignments -> 3 total items
        #expect(provider.deadlines.count == 3)

        let first = try #require(provider.deadlines.first)
        #expect(first.title == "Tugas ERD")
        #expect(first.campus == .ugm)
        #expect(first.submissionStatus == .draft)
        #expect(first.sourceURL?.absoluteString.contains("mod/assign/view.php?id=7001") == true)

        let graded = provider.deadlines.first { $0.title == "Lab Normalisasi" }
        #expect(graded?.submissionStatus == .graded)
        #expect(provider.deadlines.last?.isSubmitted == true)

        // Verify offline cache persisted WITHOUT any token string
        let rawCacheData = try Data(contentsOf: cache.fileURL(for: .ugm))
        let rawCacheText = String(data: rawCacheData, encoding: .utf8) ?? ""
        #expect(!rawCacheText.contains("mock_tok_ugm"))
        #expect(rawCacheText.contains("Tugas ERD"))

        // Verify a fresh provider instance restores cached deadlines immediately offline
        let restored = ElokUGMProvider(tokenStore: tokenStore, cache: cache, transport: transport)
        #expect(restored.isConnected == true)
        #expect(restored.deadlines.count == 3)

        // Disconnect removes Keychain credentials and offline cache
        await restored.disconnect()
        #expect(restored.isConnected == false)
        #expect(restored.deadlines.isEmpty)
        #expect(try tokenStore.load(for: .ugm) == nil)
        #expect(cache.load(for: .ugm) == nil)
    }

    @Test("Token store isolates UI and UGM credentials independently")
    func tokenStoreCampusIsolation() throws {
        let store = InMemoryLMSTokenStore()
        try store.save(LMSStoredCredentials(token: "ui-tok", accountLabel: "alice.ui", userId: 1), for: .ui)
        try store.save(LMSStoredCredentials(token: "ugm-tok", accountLabel: "budi.ugm", userId: 2), for: .ugm)

        #expect(try store.load(for: .ui)?.token == "ui-tok")
        #expect(try store.load(for: .ugm)?.token == "ugm-tok")

        try store.delete(for: .ui)
        #expect(try store.load(for: .ui) == nil)
        #expect(try store.load(for: .ugm)?.token == "ugm-tok")
    }

    @Test("LMSDeadlineAlertEvaluator prioritizes overdue and urgent unsubmitted deadlines for mascot")
    func deadlineAlertEvaluationPriority() throws {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let submittedSoon = AcademicDeadline(
            id: "1", campus: .ui, courseCode: "OS", title: "Lab 1",
            dueDate: now.addingTimeInterval(1800), submissionStatus: .submitted
        )
        let urgentDraft = AcademicDeadline(
            id: "2", campus: .ui, courseCode: "PBD", title: "Tugas 2",
            dueDate: now.addingTimeInterval(3600), submissionStatus: .draft
        )
        let overdueOpen = AcademicDeadline(
            id: "3", campus: .ui, courseCode: "SP", title: "Lab 0",
            dueDate: now.addingTimeInterval(-1200), submissionStatus: .notSubmitted
        )

        let alertWithOverdue = try #require(
            LMSDeadlineAlertEvaluator.primaryAlert(
                from: [submittedSoon, urgentDraft, overdueOpen],
                now: now,
                language: .en,
                isConnected: true
            )
        )
        #expect(alertWithOverdue.tier == .overdue)
        #expect(alertWithOverdue.isSimulated == false)

        let alertUpcoming = try #require(
            LMSDeadlineAlertEvaluator.primaryAlert(
                from: [submittedSoon, urgentDraft],
                now: now,
                language: .en,
                isConnected: true
            )
        )
        #expect(alertUpcoming.tier == .due1h)
        #expect(alertUpcoming.subtitle.contains("draft"))

        let strip = LMSDeadlineAlertEvaluator.urgentStripDeadline(from: [submittedSoon, urgentDraft], now: now)
        #expect(strip?.id == "2")

        let allClear = try #require(
            LMSDeadlineAlertEvaluator.primaryAlert(from: [submittedSoon], now: now, language: .en, isConnected: true)
        )
        #expect(allClear.tier == .allClear)

        #expect(LMSDeadlineAlertEvaluator.primaryAlert(from: [urgentDraft], now: now, language: .en, isConnected: false) == nil)
    }
}
