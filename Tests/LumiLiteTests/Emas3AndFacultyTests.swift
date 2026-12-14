import Foundation
import Testing
@testable import LumiLiteCore

// MARK: - Deterministic Test Doubles

private final class MockEmasTransport: URLDataTransport, @unchecked Sendable {
    private let handler: (URLRequest) throws -> (Data, Int)

    init(_ handler: @escaping (URLRequest) throws -> (Data, Int)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, statusCode) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://emas3.ui.ac.id")!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
        return (data, response)
    }
}

@MainActor
private final class MockEmasWebSyncEngine: EphemeralWebSyncRunning {
    var isActive: Bool = false
    var capturedRequests: [EphemeralWebSyncRequest] = []
    var cancelCount: Int = 0
    var handler: (EphemeralWebSyncRequest) throws -> EphemeralWebSyncResult

    init(handler: @escaping (EphemeralWebSyncRequest) throws -> EphemeralWebSyncResult) {
        self.handler = handler
    }

    func run(request: EphemeralWebSyncRequest) async throws -> EphemeralWebSyncResult {
        capturedRequests.append(request)
        isActive = true
        defer { isActive = false }
        return try handler(request)
    }

    func cancel() {
        cancelCount += 1
        isActive = false
    }
}

// MARK: - Test Suite

@Suite("Emas3AndFacultyTests")
@MainActor
struct Emas3AndFacultyTests {

    // MARK: - 1. EMAS 3 Keychain & Offline Cache Isolation from SCELE

    @Test("Emas3UIProvider isolates Keychain namespace (ui-emas3) and offline cache from SceleUIProvider")
    func emas3KeychainAndCacheIsolationFromScele() async throws {
        let now = Date()
        let dueScele = Int(now.addingTimeInterval(4 * 3600).timeIntervalSince1970)
        let dueEmas = Int(now.addingTimeInterval(6 * 3600).timeIntervalSince1970)

        let sceleTransport = makeMoodleTransport(
            token: "scele_secret_tok",
            userId: 10,
            username: "evans.fasilkom",
            fullName: "Evans Fasilkom",
            courseId: 100,
            courseCode: "CSGE602022",
            courseName: "Sistem Operasi",
            assignId: 501,
            assignTitle: "Lab 1 OS",
            dueEpoch: dueScele,
            baseURL: "https://scele.cs.ui.ac.id"
        )

        let emasTransport = makeMoodleTransport(
            token: "emas3_secret_tok",
            userId: 20,
            username: "evans.ui",
            fullName: "Evans UI",
            courseId: 200,
            courseCode: "UIGE600001",
            courseName: "MPKT",
            assignId: 501,
            assignTitle: "Esai MPKT 1",
            dueEpoch: dueEmas,
            baseURL: "https://emas3.ui.ac.id"
        )

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumilite-emas3-iso-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sceleStore = InMemoryLMSTokenStore()
        let sceleCache = LMSOfflineCache(directoryURL: tempDir)
        let emasCredStore = InMemoryScheduleCredentialStore()
        let emasCache = Emas3OfflineCache(directoryURL: tempDir)

        #expect(Emas3UIProvider.keychainNamespace == "ui-emas3")
        #expect(Emas3UIProvider.keychainService == "com.lumilite.lms.ui-emas3")
        #expect(emasCache.fileURL != sceleCache.fileURL(for: .ui))
        #expect(emasCache.fileURL.lastPathComponent == "lms-cache-ui-emas3.json")

        let scele = SceleUIProvider(tokenStore: sceleStore, cache: sceleCache, transport: sceleTransport)
        let emas3 = Emas3UIProvider(credentialStore: emasCredStore, cache: emasCache, transport: emasTransport)

        try await scele.connectWithCredentials(username: "evans.fasilkom", password: "scele-plaintext-password")
        try await emas3.connectWithCredentials(username: "evans.ui", password: "emas3-plaintext-password")

        #expect(scele.isConnected == true)
        #expect(emas3.isConnected == true)
        #expect(scele.deadlines.count == 1)
        #expect(emas3.deadlines.count == 1)

        // EMAS 3 prefixes deadline IDs so raw Moodle ID 501 never collides with SCELE assign-501
        #expect(scele.deadlines[0].id == "assign-501")
        #expect(emas3.deadlines[0].id == "emas3-assign-501")

        // Offline cache must NEVER contain token or plaintext password
        let rawEmasCache = try String(contentsOf: emasCache.fileURL, encoding: .utf8)
        #expect(rawEmasCache.contains("Esai MPKT 1"))
        #expect(!rawEmasCache.contains("emas3_secret_tok"))
        #expect(!rawEmasCache.contains("emas3-plaintext-password"))

        // Keychain entry must NEVER contain plaintext password
        let rawKeychainData = try #require(
            try emasCredStore.load(service: Emas3UIProvider.keychainService, account: Emas3UIProvider.keychainAccount)
        )
        let rawKeychainText = String(data: rawKeychainData, encoding: .utf8) ?? ""
        #expect(rawKeychainText.contains("emas3_secret_tok"))
        #expect(!rawKeychainText.contains("emas3-plaintext-password"))

        // Fresh Emas3UIProvider restores deadlines and connected state offline
        let restoredEmas3 = Emas3UIProvider(credentialStore: emasCredStore, cache: emasCache, transport: emasTransport)
        #expect(restoredEmas3.isConnected == true)
        #expect(restoredEmas3.deadlines.count == 1)
        #expect(restoredEmas3.deadlines[0].title == "Esai MPKT 1")

        // Disconnecting EMAS 3 clears ONLY EMAS 3 credentials & cache, leaving SCELE untouched
        await restoredEmas3.disconnect()
        #expect(restoredEmas3.isConnected == false)
        #expect(restoredEmas3.deadlines.isEmpty)
        #expect(try emasCredStore.load(service: Emas3UIProvider.keychainService, account: Emas3UIProvider.keychainAccount) == nil)
        #expect(emasCache.load() == nil)

        #expect(try sceleStore.load(for: .ui)?.token == "scele_secret_tok")
        #expect(sceleCache.load(for: .ui)?.deadlines.count == 1)
    }

    // MARK: - 2. EMAS 3 Auth Modes (Security Key + CAS SSO WebView Fallback)

    @Test("Emas3UIProvider supports Security Key paste, detects CAS SSO rejection, and syncs via EphemeralWebSyncEngine")
    func emas3AuthModesAndWebViewFallback() async throws {
        let now = Date()
        let dueSoon = Int(now.addingTimeInterval(5 * 3600).timeIntervalSince1970)

        let ssoOnlyTransport = MockEmasTransport { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            if request.url?.path.hasSuffix("login/token.php") == true {
                return (Data(#"{"error":"You cannot create a token","errorcode":"cannotcreatetoken"}"#.utf8), 200)
            }
            if body.contains("core_webservice_get_site_info") {
                return (Data(#"{"userid":77,"username":"nadia.ui","fullname":"Nadia Putri","sitename":"EMAS 3 UI"}"#.utf8), 200)
            }
            if body.contains("core_course_get_enrolled_courses_by_timeline_classification") {
                return (Data(#"{"courses":[{"id":301,"shortname":"MPK-01","fullname":"Agama"}]}"#.utf8), 200)
            }
            if body.contains("core_calendar_get_action_events_by_timesort") {
                return (Data(#"{"events":[],"lastid":0}"#.utf8), 200)
            }
            if body.contains("mod_assign_get_assignments") {
                let json = """
                {"courses":[{"id":301,"shortname":"MPK-01","fullname":"Agama","assignments":[{"id":801,"cmid":9100,"name":"Refleksi Pekanan","duedate":\(dueSoon)}]}]}
                """
                return (Data(json.utf8), 200)
            }
            if body.contains("mod_assign_get_submission_status") {
                return (Data(#"{"lastattempt":{"submission":{"status":"new"},"gradingstatus":"notgraded"}}"#.utf8), 200)
            }
            return (Data("{}".utf8), 200)
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumilite-emas3-auth-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let ajaxPayload = """
        [
          {
            "error": false,
            "data": {
              "events": [
                {
                  "id": 4401,
                  "instance": 910,
                  "modulename": "assign",
                  "name": "Tugas Makalah MPKT",
                  "timesort": \(dueSoon),
                  "course": {"id": 301, "shortname": "UIGE600001", "fullname": "MPKT"},
                  "action": {"url": "https://emas3.ui.ac.id/mod/assign/view.php?id=9910"}
                }
              ],
              "lastid": 4401
            }
          }
        ]
        """

        let mockWebEngine = MockEmasWebSyncEngine { _ in
            EphemeralWebSyncResult(
                finalURL: URL(string: "https://emas3.ui.ac.id/my/")!,
                interceptedPayloads: ["lib/ajax/service.php?info=core_calendar_get_action_events_by_timesort": ajaxPayload],
                pageHTML: #"<span class="usertext">Nadia Putri</span>"#
            )
        }

        let provider = Emas3UIProvider(
            credentialStore: InMemoryScheduleCredentialStore(),
            cache: Emas3OfflineCache(directoryURL: tempDir),
            syncEngine: mockWebEngine,
            transport: ssoOnlyTransport
        )

        #expect(provider.securityKeyGuideURL.absoluteString == "https://emas3.ui.ac.id/user/managetoken.php")

        // 1. Credential login rejected by CAS SSO policy -> suggests Security Key & WebSync fallback
        do {
            try await provider.connectWithCredentials(username: "nadia.ui", password: "secret")
            Issue.record("Expected ssoTokenUnsupported error for CAS SSO-only account")
        } catch let err as MoodleClientError {
            #expect(err.suggestsSecurityKeyFallback == true)
            #expect(provider.lastErrorSuggestsSecurityKey == true)
            #expect(provider.lastErrorSuggestsWebSyncFallback == true)
            #expect(provider.lastError?.contains("EMAS 3") == true)
        }

        // 2. Fallback to EphemeralWebSyncEngine captures Moodle 4.x AJAX deadlines cleanly
        try await provider.connectWithWebSync()
        #expect(provider.isConnected == true)
        #expect(provider.activeAuthMode == .ephemeralWebView)
        #expect(provider.accountFullName == "Nadia Putri")
        #expect(provider.deadlines.count == 1)
        #expect(provider.deadlines[0].id == "emas3-assign-910")
        #expect(provider.deadlines[0].title == "Tugas Makalah MPKT")
        #expect(mockWebEngine.capturedRequests.count == 1)
        #expect(mockWebEngine.capturedRequests[0].allowedHosts.contains("sso.ui.ac.id"))
        #expect(mockWebEngine.capturedRequests[0].allowedHosts.contains("emas3.ui.ac.id"))

        // 3. Manual Security Key paste upgrades to REST token mode
        try await provider.connectWithToken("manual_security_key_emas3")
        #expect(provider.isConnected == true)
        #expect(provider.activeAuthMode == .restToken)
        #expect(provider.deadlines.count == 1)
        #expect(provider.deadlines[0].id == "emas3-assign-801")
        #expect(provider.deadlines[0].title == "Refleksi Pekanan")
    }

    // MARK: - 3. UIFacultyMode Default & UIAggregatedLMSProvider Merge/Deduplication

    @Test("UIFacultyMode defaults to .fasilkom and UIAggregatedLMSProvider merges & deduplicates in Fasilkom and Non-Fasilkom modes")
    func uiFacultyModeDefaultAndAggregatedMergeDedup() async throws {
        #expect(UIFacultyMode.defaultMode == .fasilkom)

        // Codable round-trip
        let encoded = try JSONEncoder().encode(UIFacultyMode.nonFasilkom)
        let decoded = try JSONDecoder().decode(UIFacultyMode.self, from: encoded)
        #expect(decoded == .nonFasilkom)

        let now = Date()
        let dueSame = Int(now.addingTimeInterval(3 * 3600).timeIntervalSince1970)
        let dueUniqueScele = Int(now.addingTimeInterval(5 * 3600).timeIntervalSince1970)
        let dueUniqueEmas = Int(now.addingTimeInterval(7 * 3600).timeIntervalSince1970)

        // SCELE has:
        // - assign 501 ("Lab OS", unique to SCELE, notSubmitted)
        // - assign 600 ("Tugas MPKT 1", overlaps semantically with EMAS 3, notSubmitted on SCELE)
        let sceleTransport = MockEmasTransport { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            if request.url?.path.hasSuffix("login/token.php") == true {
                return (Data(#"{"token":"tok_scele"}"#.utf8), 200)
            }
            if body.contains("core_webservice_get_site_info") {
                return (Data(#"{"userid":1,"username":"evans.cs","fullname":"Evans CS","sitename":"SCELE"}"#.utf8), 200)
            }
            if body.contains("core_course_get_enrolled_courses_by_timeline_classification") {
                return (Data(#"{"courses":[{"id":1,"shortname":"CSGE602022","fullname":"Sistem Operasi"},{"id":2,"shortname":"UIGE600001","fullname":"MPKT"}]}"#.utf8), 200)
            }
            if body.contains("core_calendar_get_action_events_by_timesort") {
                return (Data(#"{"events":[],"lastid":0}"#.utf8), 200)
            }
            if body.contains("mod_assign_get_assignments") {
                let json = """
                {
                  "courses": [
                    {
                      "id": 1, "shortname": "CSGE602022", "fullname": "Sistem Operasi",
                      "assignments": [{"id": 501, "cmid": 1001, "name": "Lab OS", "duedate": \(dueUniqueScele)}]
                    },
                    {
                      "id": 2, "shortname": "UIGE600001", "fullname": "MPKT",
                      "assignments": [{"id": 600, "cmid": 1002, "name": "Tugas MPKT 1", "duedate": \(dueSame)}]
                    }
                  ]
                }
                """
                return (Data(json.utf8), 200)
            }
            if body.contains("mod_assign_get_submission_status") {
                return (Data(#"{"lastattempt":{"submission":{"status":"new"},"gradingstatus":"notgraded"}}"#.utf8), 200)
            }
            return (Data("{}".utf8), 200)
        }

        // EMAS 3 has:
        // - assign 501 ("Kuis Hukum", DIFFERENT course with same raw Moodle ID 501!)
        // - assign 777 ("Tugas MPKT 1", SAME course & due minute as SCELE, already submitted on EMAS 3!)
        let emasTransport = MockEmasTransport { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            if request.url?.path.hasSuffix("login/token.php") == true {
                return (Data(#"{"token":"tok_emas3"}"#.utf8), 200)
            }
            if body.contains("core_webservice_get_site_info") {
                return (Data(#"{"userid":2,"username":"evans.ui","fullname":"Evans UI","sitename":"EMAS 3"}"#.utf8), 200)
            }
            if body.contains("core_course_get_enrolled_courses_by_timeline_classification") {
                return (Data(#"{"courses":[{"id":10,"shortname":"HKUM101","fullname":"Pengantar Hukum"},{"id":20,"shortname":"UIGE600001","fullname":"MPKT"}]}"#.utf8), 200)
            }
            if body.contains("core_calendar_get_action_events_by_timesort") {
                return (Data(#"{"events":[],"lastid":0}"#.utf8), 200)
            }
            if body.contains("mod_assign_get_assignments") {
                let json = """
                {
                  "courses": [
                    {
                      "id": 10, "shortname": "HKUM101", "fullname": "Pengantar Hukum",
                      "assignments": [{"id": 501, "cmid": 2001, "name": "Kuis Hukum", "duedate": \(dueUniqueEmas)}]
                    },
                    {
                      "id": 20, "shortname": "UIGE600001", "fullname": "MPKT",
                      "assignments": [{"id": 777, "cmid": 2002, "name": "Tugas MPKT 1", "duedate": \(dueSame)}]
                    }
                  ]
                }
                """
                return (Data(json.utf8), 200)
            }
            if body.contains("mod_assign_get_submission_status") {
                if body.contains("assignid=777") {
                    return (Data(#"{"lastattempt":{"submission":{"status":"submitted"},"gradingstatus":"notgraded"}}"#.utf8), 200)
                }
                return (Data(#"{"lastattempt":{"submission":{"status":"new"},"gradingstatus":"notgraded"}}"#.utf8), 200)
            }
            return (Data("{}".utf8), 200)
        }

        let suiteName = "com.lumilite.tests.ui.agg.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        defer { ud.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumilite-ui-agg-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scele = SceleUIProvider(
            tokenStore: InMemoryLMSTokenStore(),
            cache: LMSOfflineCache(directoryURL: tempDir),
            transport: sceleTransport
        )
        let emas3 = Emas3UIProvider(
            credentialStore: InMemoryScheduleCredentialStore(),
            cache: Emas3OfflineCache(directoryURL: tempDir),
            transport: emasTransport
        )

        let aggregated = UIAggregatedLMSProvider(scele: scele, emas3: emas3, userDefaults: ud)

        // Default mode MUST be .fasilkom with SCELE primary and EMAS 3 toggle off
        #expect(aggregated.facultyMode == .fasilkom)
        #expect(aggregated.isSceleActive == true)
        #expect(aggregated.isEmas3Active == false)
        #expect(aggregated.sourceStatuses.map(\.source) == [.scele, .emas3])
        #expect(aggregated.sourceStatuses[0].isPrimary == true)
        #expect(aggregated.sourceStatuses[1].isEnabled == false)

        try await scele.connectWithCredentials(username: "evans.cs", password: "pw")
        try await emas3.connectWithCredentials(username: "evans.ui", password: "pw")

        // In .fasilkom with EMAS 3 off -> only SCELE's 2 items visible
        #expect(aggregated.deadlines.count == 2)
        #expect(aggregated.connectionState == .connected(accountLabel: "SCELE"))

        // Enable EMAS 3 toggle in .fasilkom -> 3 unique items (Tugas MPKT 1 deduplicated & upgraded to .submitted!)
        aggregated.isEmas3SupplementEnabled = true
        #expect(aggregated.deadlines.count == 3)
        #expect(aggregated.connectionState == .connected(accountLabel: "SCELE · EMAS 3"))
        let mpktInFasilkom = try #require(aggregated.deadlines.first { $0.title == "Tugas MPKT 1" })
        #expect(mpktInFasilkom.submissionStatus == .submitted)
        // Both assign-501 ("Lab OS") and emas3-assign-501 ("Kuis Hukum") coexist without ID collision
        #expect(aggregated.deadlines.contains { $0.id == "assign-501" && $0.title == "Lab OS" })
        #expect(aggregated.deadlines.contains { $0.id == "emas3-assign-501" && $0.title == "Kuis Hukum" })

        // Switch to .nonFasilkom (SCELE supplement defaults to off) -> EMAS 3 primary only
        aggregated.facultyMode = .nonFasilkom
        #expect(aggregated.isEmas3Active == true)
        #expect(aggregated.isSceleActive == false)
        #expect(aggregated.sourceStatuses.map(\.source) == [.emas3, .scele])
        #expect(aggregated.sourceStatuses[0].isPrimary == true)
        #expect(aggregated.deadlines.count == 2)
        #expect(aggregated.connectionState == .connected(accountLabel: "EMAS 3"))

        // Enable SCELE supplement in .nonFasilkom -> merged & deduplicated with EMAS 3 primary precedence
        aggregated.isSceleSupplementEnabled = true
        #expect(aggregated.deadlines.count == 3)
        #expect(aggregated.connectionState == .connected(accountLabel: "EMAS 3 · SCELE"))
        let mpktInNonFasilkom = try #require(aggregated.deadlines.first { $0.title == "Tugas MPKT 1" })
        #expect(mpktInNonFasilkom.id == "emas3-assign-777")
        #expect(mpktInNonFasilkom.submissionStatus == .submitted)
    }

    // MARK: - 4. 2-Step Campus / UI Faculty Switch Confirmation State Machine

    @Test("CampusSwitchConfirmationStateMachine rejects final confirmation before completing Step 1 -> Step 2")
    func campusSwitchTwoStepConfirmationGuard() throws {
        // Campus switch: UI Fasilkom -> UGM
        let machine = CampusSwitchConfirmationStateMachine(
            currentProfile: .ui(.fasilkom),
            targetProfile: .ugm
        )

        #expect(machine.step == .reviewImpact)
        #expect(machine.hasProfileChange == true)
        #expect(machine.isFacultyOnlySwitch == false)
        #expect(machine.canAdvanceToStepTwo == true)
        #expect(machine.canConfirmFinal == false)

        // Direct confirmation on Step 1 MUST be rejected
        #expect(throws: CampusSwitchError.stepOneNotCompleted) {
            _ = try machine.confirmSwitch()
        }
        #expect(machine.isCompleted == false)

        // Toggle Keychain cleanup and advance Step 1 -> Step 2
        machine.clearPreviousKeychainCredentials = true
        #expect(machine.proceedToStepTwo() == true)
        #expect(machine.step == .finalConfirmation)
        #expect(machine.hasCompletedStepOne == true)
        #expect(machine.canConfirmFinal == true)

        // Going back to Step 1 revokes Step 1 completion so confirmation is rejected again
        machine.goBackToStepOne()
        #expect(machine.step == .reviewImpact)
        #expect(machine.hasCompletedStepOne == false)
        #expect(machine.canConfirmFinal == false)
        #expect(throws: CampusSwitchError.stepOneNotCompleted) {
            _ = try machine.confirmSwitch()
        }

        // Complete Step 1 -> Step 2 again and confirm
        #expect(machine.proceedToStepTwo() == true)
        let decision = try machine.confirmSwitch()
        #expect(decision.from == .ui(.fasilkom))
        #expect(decision.to == .ugm)
        #expect(decision.clearPreviousKeychainCredentials == true)
        #expect(machine.isCompleted == true)

        // Double confirmation is rejected
        #expect(throws: CampusSwitchError.alreadyCompleted) {
            _ = try machine.confirmSwitch()
        }

        // UI Faculty-only switch: Fasilkom -> Non-Fasilkom
        let facultyMachine = CampusSwitchConfirmationStateMachine(
            currentProfile: .ui(.fasilkom),
            targetProfile: .ui(.nonFasilkom)
        )
        #expect(facultyMachine.isFacultyOnlySwitch == true)
        #expect(facultyMachine.proceedToStepTwo() == true)
        let facultyDecision = try facultyMachine.confirmSwitch()
        #expect(facultyDecision.from == .ui(.fasilkom))
        #expect(facultyDecision.to == .ui(.nonFasilkom))
        #expect(facultyDecision.clearPreviousKeychainCredentials == false)

        // No-op same-profile switch is rejected
        let sameMachine = CampusSwitchConfirmationStateMachine(
            currentProfile: .itb,
            targetProfile: .itb
        )
        #expect(sameMachine.hasProfileChange == false)
        #expect(sameMachine.canAdvanceToStepTwo == false)
        #expect(sameMachine.proceedToStepTwo() == false)
        #expect(throws: CampusSwitchError.noChangeRequested) {
            _ = try sameMachine.confirmSwitch()
        }

        // Cancelled switch refuses confirmation
        let cancelledMachine = CampusSwitchConfirmationStateMachine(
            currentProfile: .ui(.fasilkom),
            targetProfile: .itb
        )
        cancelledMachine.cancel()
        #expect(cancelledMachine.isCancelled == true)
        #expect(cancelledMachine.proceedToStepTwo() == false)
        #expect(throws: CampusSwitchError.cancelled) {
            _ = try cancelledMachine.confirmSwitch()
        }
    }

    // MARK: - 5. Official Campus Domain Registry

    @Test("CampusOfficialDomainRegistry returns verified official domains for UI, UGM, and ITB")
    func officialCampusDomainRegistry() {
        let uiFasilkomHosts = CampusOfficialDomainRegistry.officialDomains(for: .ui, uiFacultyMode: .fasilkom).map(\.host)
        #expect(uiFasilkomHosts == ["sso.ui.ac.id", "scele.cs.ui.ac.id", "emas3.ui.ac.id", "slcm.ui.ac.id"])

        let uiNonFasilkomHosts = CampusOfficialDomainRegistry.officialDomains(for: .ui, uiFacultyMode: .nonFasilkom).map(\.host)
        #expect(uiNonFasilkomHosts == ["sso.ui.ac.id", "emas3.ui.ac.id", "scele.cs.ui.ac.id", "slcm.ui.ac.id"])

        let ugmHosts = CampusOfficialDomainRegistry.officialDomains(for: .ugm).map(\.host)
        #expect(ugmHosts == ["sso.ugm.ac.id", "elok.ugm.ac.id", "simaster.ugm.ac.id"])

        let itbHosts = CampusOfficialDomainRegistry.officialDomains(for: .itb).map(\.host)
        #expect(itbHosts.contains("sso.itb.ac.id"))
        #expect(itbHosts.contains("edunex.itb.ac.id"))
        #expect(itbHosts.contains("six.itb.ac.id"))
        #expect(itbHosts.contains("teams.microsoft.com"))
    }

    // MARK: - 6. Regression: LumiSettings Backward-Compatibility, Faculty Summaries & Briefing

    @Test("LumiSettings decodes legacy JSON with uiFacultyMode == .fasilkom and syncs UI LMS toggles cleanly")
    func lumiSettingsLegacyDecodeAndFacultyToggles() throws {
        // Legacy JSON with zero UI faculty fields
        let legacyJSON = #"{"theme":"dark","campusProfile":"ui","language":"id"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(LumiSettings.self, from: legacyJSON)
        #expect(decoded.campusProfile == .ui)
        #expect(decoded.uiFacultyMode == .fasilkom)
        #expect(decoded.uiSceleEnabled == true)
        #expect(decoded.uiEmas3Enabled == false)
        #expect(decoded.isUISceleActive == true)
        #expect(decoded.isUIEmas3Active == false)
        #expect(decoded.activeAcademicProfile == .ui(.fasilkom))

        let suiteName = "com.lumilite.tests.settings.faculty.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        defer { ud.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: ud, key: "test.faculty.settings")
        #expect(store.settings.uiFacultyMode == .fasilkom)
        #expect(store.settings.uiSceleEnabled == true)
        #expect(store.settings.uiEmas3Enabled == false)

        // Switching to Non-Fasilkom enables EMAS 3 by default and disables optional SCELE
        store.setUIFacultyMode(.nonFasilkom)
        #expect(store.settings.uiFacultyMode == .nonFasilkom)
        #expect(store.settings.uiEmas3Enabled == true)
        #expect(store.settings.uiSceleEnabled == false)

        // Enabling optional SCELE keeps EMAS 3 enabled
        store.setUILMSSource(.scele, enabled: true)
        #expect(store.settings.uiSceleEnabled == true)
        #expect(store.settings.uiEmas3Enabled == true)

        // Attempting to turn off primary source (EMAS 3 in nonFasilkom) keeps primary active
        store.setUILMSSource(.emas3, enabled: false)
        #expect(store.settings.uiEmas3Enabled == true)

        // Reload persists faculty mode & toggles
        let reloaded = SettingsStore(userDefaults: ud, key: "test.faculty.settings")
        #expect(reloaded.settings.uiFacultyMode == .nonFasilkom)
        #expect(reloaded.settings.uiEmas3Enabled == true)
        #expect(reloaded.settings.uiSceleEnabled == true)

        // Faculty-aware CampusProfile & Briefing summaries
        #expect(CampusProfile.ui.isBeta == false)
        #expect(CampusProfile.ugm.isBeta == true)
        #expect(CampusProfile.itb.isBeta == true)
        #expect(CampusProfile.ui.profileSummary(uiFacultyMode: .fasilkom, uiSceleEnabled: true, uiEmas3Enabled: false, language: .id) == "Fasilkom UI · SCELE + SLCM")
        #expect(CampusProfile.ui.profileSummary(uiFacultyMode: .nonFasilkom, uiSceleEnabled: false, uiEmas3Enabled: true, language: .id) == "Fakultas Lain di UI · EMAS 3 + SIAK NG")

        let now = Date()
        let nonFasilkomPreview = BriefingBuilder.samplePreview(campus: .ui, uiFacultyMode: .nonFasilkom, now: now, language: .id)
        #expect(nonFasilkomPreview.items.contains { $0.subtitle.contains("EMAS 3") })
        #expect(nonFasilkomPreview.items.contains { $0.subtitle.contains("SIAK NG") })
    }

    // MARK: - 7. Regression: UIAggregatedLMSProvider Wiring with LumiSettings, Alerts & Briefing

    @Test("UIAggregatedLMSProvider syncs with LumiSettings and feeds DeadlineAlertState & BriefingCardState")
    func uiAggregatedWiringFeedsAlertsAndBriefing() async throws {
        let now = Date()
        let dueScele = Int(now.addingTimeInterval(2 * 3600).timeIntervalSince1970)
        let dueEmas = Int(now.addingTimeInterval(90 * 60).timeIntervalSince1970)

        let sceleTransport = makeMoodleTransport(
            token: "tok_scele_wire",
            userId: 11,
            username: "evans.cs",
            fullName: "Evans CS",
            courseId: 101,
            courseCode: "CSGE602022",
            courseName: "Sistem Operasi",
            assignId: 101,
            assignTitle: "Lab OS",
            dueEpoch: dueScele,
            baseURL: "https://scele.cs.ui.ac.id"
        )
        let emasTransport = makeMoodleTransport(
            token: "tok_emas_wire",
            userId: 22,
            username: "evans.ui",
            fullName: "Evans UI",
            courseId: 202,
            courseCode: "UIGE600001",
            courseName: "MPKT",
            assignId: 202,
            assignTitle: "Esai MPKT",
            dueEpoch: dueEmas,
            baseURL: "https://emas3.ui.ac.id"
        )

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumilite-wire-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "com.lumilite.tests.wire.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        defer { ud.removePersistentDomain(forName: suiteName) }

        let scele = SceleUIProvider(
            tokenStore: InMemoryLMSTokenStore(),
            cache: LMSOfflineCache(directoryURL: tempDir),
            transport: sceleTransport
        )
        let emas3 = Emas3UIProvider(
            credentialStore: InMemoryScheduleCredentialStore(),
            cache: Emas3OfflineCache(directoryURL: tempDir),
            transport: emasTransport
        )
        let aggregated = UIAggregatedLMSProvider(scele: scele, emas3: emas3, userDefaults: ud)

        try await scele.connectWithCredentials(username: "evans.cs", password: "pw")
        try await emas3.connectWithCredentials(username: "evans.ui", password: "pw")

        // Apply Non-Fasilkom settings -> EMAS 3 primary, SCELE off
        var settings = LumiSettings()
        settings.uiFacultyMode = .nonFasilkom
        settings.uiEmas3Enabled = true
        settings.uiSceleEnabled = false
        aggregated.applySettings(settings)

        #expect(aggregated.deadlines.count == 1)
        #expect(aggregated.deadlines[0].resolvedSourceName == "EMAS 3")

        let alert = try #require(
            LMSDeadlineAlertEvaluator.primaryAlert(
                from: aggregated.deadlines,
                now: now,
                language: .id,
                isConnected: aggregated.isConnected
            )
        )
        #expect(alert.title.contains("Esai MPKT"))
        #expect(alert.subtitle.contains("EMAS 3"))

        let briefing = BriefingBuilder.build(
            lastActiveAt: now.addingTimeInterval(-3600),
            now: now,
            lmsDeadlines: aggregated.deadlines,
            uiFacultyMode: settings.uiFacultyMode,
            language: .id
        )
        #expect(briefing.items.contains { $0.title == "Esai MPKT" && $0.subtitle.contains("EMAS 3") })
    }

    // MARK: - 8. Regression: 2-Step Campus/Faculty Switch Cleans State & Optional Keychain

    @Test("CampusProfileSwitchExecutor resets UI state and honors optional Keychain cleanup on campus and faculty switches")
    func campusAndFacultySwitchCleansStateAndKeychain() async throws {
        let now = Date()
        let dueEpoch = Int(now.addingTimeInterval(3 * 3600).timeIntervalSince1970)

        let sceleTransport = makeMoodleTransport(
            token: "tok_scele_sw",
            userId: 1,
            username: "evans.cs",
            fullName: "Evans CS",
            courseId: 1,
            courseCode: "CS101",
            courseName: "DDP",
            assignId: 1,
            assignTitle: "TP 1",
            dueEpoch: dueEpoch,
            baseURL: "https://scele.cs.ui.ac.id"
        )
        let emasTransport = makeMoodleTransport(
            token: "tok_emas_sw",
            userId: 2,
            username: "evans.ui",
            fullName: "Evans UI",
            courseId: 2,
            courseCode: "MPK101",
            courseName: "MPKT",
            assignId: 2,
            assignTitle: "Tugas MPKT",
            dueEpoch: dueEpoch,
            baseURL: "https://emas3.ui.ac.id"
        )

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumilite-sw-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "com.lumilite.tests.switch.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        defer { ud.removePersistentDomain(forName: suiteName) }

        let sceleStore = InMemoryLMSTokenStore()
        let emasStore = InMemoryScheduleCredentialStore()
        let slcmStore = InMemoryScheduleCredentialStore()

        let scele = SceleUIProvider(tokenStore: sceleStore, cache: LMSOfflineCache(directoryURL: tempDir), transport: sceleTransport)
        let emas3 = Emas3UIProvider(credentialStore: emasStore, cache: Emas3OfflineCache(directoryURL: tempDir), transport: emasTransport)
        let uiAgg = UIAggregatedLMSProvider(scele: scele, emas3: emas3, userDefaults: ud)
        let slcm = SlcmUIProvider(credentialStore: slcmStore, cache: ScheduleOfflineCache(directoryURL: tempDir))

        try await scele.connectWithCredentials(username: "evans.cs", password: "pw")
        try await emas3.connectWithCredentials(username: "evans.ui", password: "pw")
        try slcmStore.save(Data("cookie".utf8), service: "com.lumilite.schedule.ui", account: "session")

        let settingsStore = SettingsStore(userDefaults: ud, key: "test.switch.settings")
        settingsStore.selectCampus(.ui, uiFacultyMode: .fasilkom, completeOnboarding: true)

        // 1. Faculty switch UI Fasilkom -> UI Non-Fasilkom with Keychain cleanup ON
        let facultyMachine = CampusSwitchConfirmationStateMachine(
            currentProfile: .ui(.fasilkom),
            targetProfile: .ui(.nonFasilkom),
            clearPreviousKeychainCredentials: true
        )
        #expect(facultyMachine.proceedToStepTwo() == true)
        let facultyDecision = try facultyMachine.confirmSwitch()

        var uiResetCount = 0
        await CampusProfileSwitchExecutor.execute(
            decision: facultyDecision,
            settingsStore: settingsStore,
            currentLMSProvider: uiAgg,
            currentUILMSProvider: uiAgg,
            currentScheduleProvider: slcm
        ) {
            uiResetCount += 1
        }

        #expect(uiResetCount == 1)
        #expect(settingsStore.settings.campusProfile == .ui)
        #expect(settingsStore.settings.uiFacultyMode == .nonFasilkom)
        #expect(settingsStore.settings.uiEmas3Enabled == true)
        #expect(settingsStore.settings.uiSceleEnabled == false)
        // SCELE token cleared, EMAS 3 token preserved!
        #expect(try sceleStore.load(for: .ui) == nil)
        #expect(try emasStore.load(service: Emas3UIProvider.keychainService, account: Emas3UIProvider.keychainAccount) != nil)

        // 2. Campus switch UI Non-Fasilkom -> UGM with Keychain cleanup OFF preserves EMAS 3 token
        let keepMachine = CampusSwitchConfirmationStateMachine(
            currentProfile: .ui(.nonFasilkom),
            targetProfile: .ugm,
            clearPreviousKeychainCredentials: false
        )
        #expect(keepMachine.proceedToStepTwo() == true)
        let keepDecision = try keepMachine.confirmSwitch()

        await CampusProfileSwitchExecutor.execute(
            decision: keepDecision,
            settingsStore: settingsStore,
            currentLMSProvider: uiAgg,
            currentUILMSProvider: uiAgg,
            currentScheduleProvider: slcm
        ) {
            uiResetCount += 1
        }

        #expect(uiResetCount == 2)
        #expect(settingsStore.settings.campusProfile == .ugm)
        #expect(try emasStore.load(service: Emas3UIProvider.keychainService, account: Emas3UIProvider.keychainAccount) != nil)

        // 3. Campus switch UI -> ITB with Keychain cleanup ON wipes all UI LMS tokens
        settingsStore.selectCampus(.ui, uiFacultyMode: .nonFasilkom, completeOnboarding: true)
        let wipeMachine = CampusSwitchConfirmationStateMachine(
            currentProfile: .ui(.nonFasilkom),
            targetProfile: .itb,
            clearPreviousKeychainCredentials: true
        )
        #expect(wipeMachine.proceedToStepTwo() == true)
        let wipeDecision = try wipeMachine.confirmSwitch()

        await CampusProfileSwitchExecutor.execute(
            decision: wipeDecision,
            settingsStore: settingsStore,
            currentLMSProvider: uiAgg,
            currentUILMSProvider: uiAgg,
            currentScheduleProvider: slcm
        ) {
            uiResetCount += 1
        }

        #expect(uiResetCount == 3)
        #expect(settingsStore.settings.campusProfile == .itb)
        #expect(try emasStore.load(service: Emas3UIProvider.keychainService, account: Emas3UIProvider.keychainAccount) == nil)
    }

    // MARK: - Helpers

    private func makeMoodleTransport(
        token: String,
        userId: Int,
        username: String,
        fullName: String,
        courseId: Int,
        courseCode: String,
        courseName: String,
        assignId: Int,
        assignTitle: String,
        dueEpoch: Int,
        baseURL: String
    ) -> MockEmasTransport {
        MockEmasTransport { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            if request.url?.path.hasSuffix("login/token.php") == true {
                return (Data(#"{"token":"\#(token)"}"#.utf8), 200)
            }
            if body.contains("core_webservice_get_site_info") {
                return (Data(#"{"userid":\#(userId),"username":"\#(username)","fullname":"\#(fullName)","sitename":"Moodle"}"#.utf8), 200)
            }
            if body.contains("core_course_get_enrolled_courses_by_timeline_classification") {
                return (Data(#"{"courses":[{"id":\#(courseId),"shortname":"\#(courseCode)","fullname":"\#(courseName)"}]}"#.utf8), 200)
            }
            if body.contains("core_calendar_get_action_events_by_timesort") {
                return (Data(#"{"events":[],"lastid":0}"#.utf8), 200)
            }
            if body.contains("mod_assign_get_assignments") {
                let json = """
                {
                  "courses": [
                    {
                      "id": \(courseId),
                      "shortname": "\(courseCode)",
                      "fullname": "\(courseName)",
                      "assignments": [
                        {"id": \(assignId), "cmid": \(assignId + 1000), "name": "\(assignTitle)", "duedate": \(dueEpoch)}
                      ]
                    }
                  ]
                }
                """
                return (Data(json.utf8), 200)
            }
            if body.contains("mod_assign_get_submission_status") {
                return (Data(#"{"lastattempt":{"submission":{"status":"new"},"gradingstatus":"notgraded"}}"#.utf8), 200)
            }
            return (Data(#"{"url":"\#(baseURL)"}"#.utf8), 200)
        }
    }
}
