import AppKit
import Foundation
import Testing
import WebKit
@testable import LumiLiteCore

// MARK: - Deterministic Test Doubles

@MainActor
private final class MockWebSyncEngine: EphemeralWebSyncRunning {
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

private final class MockHTTPTransport: URLDataTransport, @unchecked Sendable {
    private let handler: (URLRequest) throws -> (Data, Int, [String: String])

    init(_ handler: @escaping (URLRequest) throws -> (Data, Int, [String: String])) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, statusCode, headers) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.invalid")!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: headers
        )!
        return (data, response)
    }
}

@Suite("ScheduleAndITBTests")
@MainActor
struct ScheduleAndITBTests {

    // MARK: - 1. SLCM UI Schedule Tests

    @Test("SLCM UI parses /course-plan/me/schedule + /classes, maps day_code 1..7, and caches offline")
    func slcmUIScheduleParsingAndSync() async throws {
        let scheduleJSON = """
        {
          "data": [
            {
              "day_code": 1,
              "start_time": "08.00",
              "end_time": "09.40",
              "course_code": "CSGE602022",
              "course_name": "Sistem Operasi",
              "room_name": "Gedung Baru A2.03",
              "lecturer": "Dr. Rahmat"
            },
            {
              "day_code": 5,
              "start_time": "13:00",
              "end_time": "14:40",
              "course_code": "CSCM602023",
              "course_name": "Pemrograman Lanjut",
              "ruang": "Lab 1103",
              "class_name": "Adpro-B"
            },
            {
              "day_code": 7,
              "start_time": "10.00",
              "end_time": "11.00",
              "course_code": "UIGE600001",
              "course_name": "MPKT",
              "room": "Audit"
            }
          ]
        }
        """

        let classesJSON = """
        {
          "data": [
            {
              "course_name": "Sistem Operasi",
              "class_name": "OS-A"
            }
          ]
        }
        """

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-slcm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockEngine = MockWebSyncEngine { _ in
            EphemeralWebSyncResult(
                finalURL: SlcmUIProvider.schedulePageURL,
                interceptedPayloads: [
                    "/course-plan/me/schedule": scheduleJSON,
                    "/course-plan/me/classes": classesJSON
                ],
                cookies: [CapturedCookie(name: "slcm_session", value: "tok123", domain: "slcm.ui.ac.id")]
            )
        }
        let credStore = InMemoryScheduleCredentialStore()
        let cache = ScheduleOfflineCache(directoryURL: tempDir)

        let provider = SlcmUIProvider(syncEngine: mockEngine, credentialStore: credStore, cache: cache)
        let sessions = try await provider.fetchWeeklySchedule()

        #expect(sessions.count == 3)
        // day_code 7 (Sunday) -> weekday 1 sorts first
        #expect(sessions[0].weekday == 1)
        #expect(sessions[0].courseName == "MPKT")
        #expect(sessions[0].location == "Audit")

        // day_code 1 (Monday) -> weekday 2, enriched with "OS-A" from classes payload
        #expect(sessions[1].weekday == 2)
        #expect(sessions[1].courseCode == "CSGE602022")
        #expect(sessions[1].courseName == "Sistem Operasi (OS-A)")
        #expect(sessions[1].formattedTimeRange == "08:00 - 09:40")
        #expect(sessions[1].location == "Gedung Baru A2.03")

        // day_code 5 (Friday) -> weekday 6
        #expect(sessions[2].weekday == 6)
        #expect(sessions[2].courseName == "Pemrograman Lanjut (Adpro-B)")
        #expect(sessions[2].location == "Lab 1103")

        // Verify offline cache & Keychain restoration in a fresh provider instance
        let restored = SlcmUIProvider(syncEngine: mockEngine, credentialStore: credStore, cache: cache)
        #expect(restored.cachedSessions.count == 3)
        #expect(restored.lastSyncedAt != nil)

        await restored.disconnect()
        #expect(restored.cachedSessions.isEmpty)
        #expect(restored.connectionState == .disconnected)
        #expect(cache.load(for: "ui") == nil)
    }

    // MARK: - 2. SIMASTER UGM Schedule & Optional E-Learning Tests

    @Test("SIMASTER UGM parses /akademik/mhs_jadwal_kuliah/content/ HTML and optional E-Learning tasks")
    func simasterUGMScheduleAndELearningParsing() async throws {
        let simasterHTML = """
        <table class="table table-bordered">
          <thead><tr><th>Hari</th><th>Jam</th><th>Mata Kuliah</th><th>Ruang</th><th>Dosen</th></tr></thead>
          <tbody>
            <tr><th colspan="5">Senin</th></tr>
            <tr>
              <td>1</td>
              <td>07:30 - 09:10</td>
              <td>MII-2201 Basis Data &amp; Analitik</td>
              <td>S2.104</td>
              <td>Dr. Budi Santoso</td>
            </tr>
            <tr>
              <td>Rabu</td>
              <td>10.00-11.40</td>
              <td>MII-2202</td>
              <td>Sistem Operasi</td>
              <td>Lab Komputasi 2</td>
            </tr>
            <tr>
              <td>Jum'at</td>
              <td>13:30 - 15:10</td>
              <td>TIF3101 Rekayasa Perangkat Lunak</td>
              <td>G.302</td>
              <td>Prof. Siti</td>
            </tr>
          </tbody>
        </table>
        """

        let elearningHTML = """
        <table>
          <tr><td>Basis Data</td><td>Tugas Normalisasi BCNF</td><td>2026-12-20 23:59</td><td>Belum dikumpulkan</td></tr>
          <tr><td>Sistem Operasi</td><td>Lab Process Scheduling</td><td>2026-12-18 18:00</td><td>Terkumpul</td></tr>
        </table>
        """

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-simaster-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockEngine = MockWebSyncEngine { _ in
            EphemeralWebSyncResult(
                finalURL: SimasterUGMProvider.schedulePageURL,
                interceptedPayloads: [
                    "/akademik/mhs_jadwal_kuliah/content/": simasterHTML,
                    "/elearning/tugas": elearningHTML
                ],
                cookies: [CapturedCookie(name: "ci_session", value: "ugm_sess", domain: "simaster.ugm.ac.id")]
            )
        }
        let credStore = InMemoryScheduleCredentialStore()
        let cache = ScheduleOfflineCache(directoryURL: tempDir)

        let provider = SimasterUGMProvider(syncEngine: mockEngine, credentialStore: credStore, cache: cache)
        let sessions = try await provider.fetchWeeklySchedule()

        #expect(sessions.count == 3)
        #expect(sessions[0].weekday == 2) // Senin
        #expect(sessions[0].courseCode == "MII-2201")
        #expect(sessions[0].courseName == "Basis Data & Analitik")
        #expect(sessions[0].formattedTimeRange == "07:30 - 09:10")
        #expect(sessions[0].location == "S2.104")
        #expect(sessions[0].lecturer == "Dr. Budi Santoso")

        #expect(sessions[1].weekday == 4) // Rabu
        #expect(sessions[1].courseCode == "MII-2202")
        #expect(sessions[1].courseName == "Sistem Operasi")
        #expect(sessions[1].location == "Lab Komputasi 2")

        #expect(sessions[2].weekday == 6) // Jum'at
        #expect(sessions[2].courseCode == "TIF3101")
        #expect(sessions[2].location == "G.302")

        #expect(provider.elearningDeadlines.count == 2)
        #expect(provider.elearningDeadlines[0].title == "Lab Process Scheduling")
        #expect(provider.elearningDeadlines[0].submissionStatus == .submitted)
        #expect(provider.elearningDeadlines[1].title == "Tugas Normalisasi BCNF")
        #expect(provider.elearningDeadlines[1].submissionStatus == .notSubmitted)
    }

    @Test("SIMASTER UGM parses real 8-column table with <br/>-separated meetings and empty schedule")
    func simasterUGMParsesRealEightColumnScheduleHTML() {
        let realSimasterHTML = """
        <table class="table table-striped table-bordered table-hover">
          <thead>
            <tr>
              <th>No</th><th>Kode MK</th><th>Nama Mata Kuliah</th><th>SKS</th>
              <th>Kelas</th><th>Pengambilan Ke</th><th>Dosen</th><th>Jadwal Kuliah</th>
            </tr>
          </thead>
          <tbody>
            <tr>
              <td class="text-center">1</td>
              <td>MMM1102</td>
              <td>KALKULUS II</td>
              <td class="text-center">3</td>
              <td nowrap>KAL-I</td>
              <td class="text-center">1</td>
              <td nowrap>Dr. Nanang Susyanto</td>
              <td nowrap>Senin, 07:30-09:10 Ruang S1.204<br/>Rabu, 09:30-10:20 Ruang S1.204</td>
            </tr>
            <tr>
              <td class="text-center">2</td>
              <td>UNU1010</td>
              <td>PANCASILA</td>
              <td class="text-center">2</td>
              <td nowrap>ILKOM</td>
              <td class="text-center">1</td>
              <td nowrap></td>
              <td nowrap></td>
            </tr>
          </tbody>
        </table>
        """

        let parsed = SimasterUGMProvider.parseScheduleHTML(realSimasterHTML)
        #expect(parsed.count == 2)
        #expect(parsed[0].weekday == 2) // Senin
        #expect(parsed[0].courseCode == "MMM1102")
        #expect(parsed[0].courseName == "KALKULUS II (KAL-I)")
        #expect(parsed[0].formattedTimeRange == "07:30 - 09:10")
        #expect(parsed[0].location == "S1.204")
        #expect(parsed[0].lecturer == "Dr. Nanang Susyanto")

        #expect(parsed[1].weekday == 4) // Rabu
        #expect(parsed[1].courseCode == "MMM1102")
        #expect(parsed[1].formattedTimeRange == "09:30 - 10:20")
        #expect(parsed[1].location == "S1.204")

        #expect(SimasterUGMProvider.parseScheduleHTML("<table><tbody></tbody></table>").isEmpty)
    }

    // MARK: - 3. SIX ITB Read-Only Schedule Tests

    @Test("SIX ITB parses /home, /statusmhs, monthly timetable grid, rejects lecturer & datainduk redirects")
    func sixITBScheduleParsingAndPipeline() async throws {
        // Lecturer account rejection
        let lecturerHome = #"<a href="/app/dosen:19800101">Portal Dosen</a><a href="/logout">Logout</a>"#
        #expect(throws: SixScheduleError.notStudentAccount) {
            _ = try SixITBScheduleProvider.parseNIM(from: lecturerHome)
        }

        // Private redirect path detection
        #expect(SixITBScheduleProvider.isPrivateBlockedPath("/statusmhs/datainduk/summary/9912"))
        #expect(SixITBScheduleProvider.isPrivateBlockedPath("/controlpanel/user"))
        #expect(!SixITBScheduleProvider.isPrivateBlockedPath("/app/mahasiswa:13522001/statusmhs"))

        let homeHTML = #"<a class="navbar-brand" href="/home?context=mahasiswa:13522001">SIX</a><a href="/logout">Logout</a>"#
        let statusHTML = """
        <a class="dropdown-toggle"><i class="fa fa-user-circle-o"></i> Budi Pratama</a>
        <a href="/app/mahasiswa:13522001+2026-1/kelas/jadwal/mahasiswa/98765">Jadwal</a>
        <div class="panel"><div class="panel-title">Daftar Mata Kuliah Semester 1-2026/2027</div></div>
        <a href="/logout">Logout</a>
        """
        let timetableHTML = """
        <table>
          <thead><tr><th>Sen</th><th>Sel</th><th>Rab</th><th>Kam</th><th>Jum</th><th>Sab</th><th>Min</th></tr></thead>
          <tbody>
            <tr>
              <td>
                <div>7</div>
                <div title="Pemrograman Berorientasi Objek (Kuliah)">
                  <a data-url="/app/mahasiswa:13522001+2026-1/kelas/pertemuan/501/mhs/98765" data-kuliah="IF2210 Pemrograman Berorientasi Objek">
                    <small>08:00-10:00 <strong>IF2210</strong> Pemrograman Berorientasi Objek (Kuliah 7602)</small>
                  </a>
                </div>
              </td>
              <td><div>8</div></td>
              <td>
                <div>9</div>
                <div title="Ekowisata Bahari (Kuliah)">
                  <span class="text-muted"><small>13:00-15:00 <strong>KL2103</strong> Ekowisata (Kuliah R.SG PWK LT.6)</small></span>
                </div>
              </td>
              <td><div>10</div></td>
              <td><div>11</div></td>
              <td><div>12</div></td>
              <td><div>13</div></td>
            </tr>
            <tr>
              <td>
                <div>14</div>
                <div title="Pemrograman Berorientasi Objek (Kuliah)">
                  <a data-url="/app/mahasiswa:13522001+2026-1/kelas/pertemuan/502/mhs/98765" data-kuliah="IF2210 Pemrograman Berorientasi Objek">
                    <small>08:00-10:00 <strong>IF2210</strong> Pemrograman Berorientasi Objek (Kuliah 7602)</small>
                  </a>
                </div>
              </td>
              <td><div>15</div></td><td><div>16</div></td><td><div>17</div></td><td><div>18</div></td><td><div>19</div></td><td><div>20</div></td>
            </tr>
          </tbody>
        </table>
        <a href="/logout">Logout</a>
        """

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-six-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockEngine = MockWebSyncEngine { _ in
            EphemeralWebSyncResult(
                finalURL: URL(string: "https://six.itb.ac.id/home")!,
                cookies: [CapturedCookie(name: "khongguan", value: "abc123.token-ok", domain: "six.itb.ac.id")]
            )
        }
        let transport = MockHTTPTransport { request in
            let path = request.url?.path ?? ""
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Cookie") == "khongguan=abc123.token-ok")
            if path == "/home" {
                return (Data(homeHTML.utf8), 200, [:])
            }
            if path.contains("/statusmhs") {
                return (Data(statusHTML.utf8), 200, [:])
            }
            if path.contains("/kelas/jadwal/mahasiswa/98765") {
                return (Data(timetableHTML.utf8), 200, [:])
            }
            return (Data("not found".utf8), 404, [:])
        }

        let provider = SixITBScheduleProvider(
            syncEngine: mockEngine,
            credentialStore: InMemoryScheduleCredentialStore(),
            cache: ScheduleOfflineCache(directoryURL: tempDir),
            transport: transport
        )

        try await provider.connect()

        // Duplicate Monday meeting across weeks 1 and 2 must collapse into 1 weekly ClassSession
        #expect(provider.cachedSessions.count == 2)
        #expect(provider.cachedSessions[0].weekday == 2) // Monday
        #expect(provider.cachedSessions[0].courseCode == "IF2210")
        #expect(provider.cachedSessions[0].location == "7602")
        #expect(provider.cachedSessions[0].formattedTimeRange == "08:00 - 10:00")

        #expect(provider.cachedSessions[1].weekday == 4) // Wednesday
        #expect(provider.cachedSessions[1].courseCode == "KL2103")
        #expect(provider.cachedSessions[1].courseName == "Ekowisata Bahari")
        #expect(provider.cachedSessions[1].location == "R.SG PWK LT.6")
        #expect(provider.connectionState == .connected(accountLabel: "Budi Pratama (13522001)"))
    }

    // MARK: - 4. Edunex ITB LMS Tests

    @Test("Edunex ITB extracts JWT from localStorage.auth, parses courses/tasks/exams, and handles quirks & 401")
    func edunexITBParsingAndPipeline() async throws {
        let fakeJWT = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMzUyMjAwMSJ9.sig123"
        let authStorageJSON = #"{"accessToken":"\#(fakeJWT)","refreshToken":"ignored","verified":true}"#
        let extracted = try EdunexRESTClient.extractAccessToken(fromLocalStorageAuthJSON: authStorageJSON)
        #expect(extracted == fakeJWT)

        #expect(throws: EdunexClientError.invalidAccessToken) {
            _ = try EdunexRESTClient.extractAccessToken(fromLocalStorageAuthJSON: #"{"accessToken":"not-a-jwt"}"#)
        }

        // Lecturer rejection on /login/me
        #expect(throws: EdunexClientError.notStudentAccount) {
            _ = try EdunexRESTClient.parseLoginMe(Data(#"{"id":9,"name":"Dosen","level":"LECTURER"}"#.utf8))
        }

        let coursesJSON = """
        [
          {"course_id": 1001, "course_code": "IF3110", "courses_name": "Pengembangan Aplikasi Berbasis Web", "class_id": 10, "class_name": "IF3110-01", "semester": 1, "year": 2026},
          {"course_id": 1002, "course_code": "IF3110", "courses_name": "Pengembangan Aplikasi Berbasis Web [Parent Class]", "class_id": 10, "class_name": "IF3110-01", "semester": 1, "year": 2026}
        ]
        """

        let childTasksJSON = """
        {
          "meta": {"total": 2},
          "data": [
            {
              "id": 7001,
              "attributes": {
                "course_id": 1001,
                "course_name": "Pengembangan Aplikasi Berbasis Web",
                "name": "Milestone 1 REST API",
                "files": null,
                "end_at": "2026-12-20T23:59:00+07:00",
                "open_status": "open",
                "show_score": 0,
                "answers": [
                  {
                    "id": 8801,
                    "is_sent": 0,
                    "sent_at": "2026-12-15 10:00:00",
                    "updated_at": "2026-12-15 10:05:00"
                  }
                ]
              }
            },
            {
              "id": 7002,
              "attributes": {
                "course_id": 1001,
                "name": "Tugas 0 Setup",
                "files": [],
                "end_at": "2026-12-15 21:00:00",
                "open_status": "open",
                "show_score": true,
                "answers": [
                  {
                    "id": 8802,
                    "is_sent": "1",
                    "score": 95,
                    "verified_at": "2026-12-15 22:00:00",
                    "updated_at": "2026-12-15 20:00:00"
                  }
                ]
              }
            }
          ]
        }
        """

        let parentTasksJSON = #"{"meta":{"total":0},"data":[]}"#
        let examsJSON = """
        {
          "data": [
            {
              "id": 9101,
              "attributes": {
                "title": "UTS Web Engineering",
                "start_at": "2026-12-22T08:00:00+07:00",
                "end_at": "2026-12-22T10:00:00+07:00"
              }
            }
          ]
        }
        """

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-edunex-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockEngine = MockWebSyncEngine { _ in
            EphemeralWebSyncResult(
                finalURL: URL(string: "https://edunex.itb.ac.id/")!,
                localStorageValue: authStorageJSON
            )
        }
        let transport = MockHTTPTransport { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(fakeJWT)")
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr.contains("/login/me") {
                return (Data(#"{"id":55,"name":"Rina Kusuma","code":"13522001","level":"STUDENT"}"#.utf8), 200, [:])
            }
            if urlStr.contains("/course/presences/list") {
                return (Data(coursesJSON.utf8), 200, [:])
            }
            if urlStr.contains("/course/tasks") && urlStr.contains("1001") {
                return (Data(childTasksJSON.utf8), 200, [:])
            }
            if urlStr.contains("/course/tasks") && urlStr.contains("1002") {
                return (Data(parentTasksJSON.utf8), 200, [:])
            }
            if urlStr.contains("/exam/exams") && urlStr.contains("1001") {
                return (Data(examsJSON.utf8), 200, [:])
            }
            return (Data(#"{"data":[]}"#.utf8), 200, [:])
        }

        let provider = EdunexITBProvider(
            syncEngine: mockEngine,
            credentialStore: InMemoryScheduleCredentialStore(),
            cache: ITBLMSOfflineCache(directoryURL: tempDir),
            transport: transport
        )

        try await provider.connect()

        #expect(provider.isConnected == true)
        #expect(provider.accountFullName == "Rina Kusuma")
        #expect(provider.deadlines.count == 3)

        // Unsubmitted/draft items sort before graded items
        #expect(provider.deadlines[0].title == "Milestone 1 REST API")
        #expect(provider.deadlines[0].submissionStatus == .draft)
        #expect(provider.deadlines[1].title == "UTS Web Engineering")
        #expect(provider.deadlines[1].submissionStatus == .notSubmitted)
        #expect(provider.deadlines[2].title == "Tugas 0 Setup")
        #expect(provider.deadlines[2].submissionStatus == .graded)
    }

    // MARK: - 5. Microsoft Teams Assignments & Aggregated ITB Provider Tests

    @Test("Microsoft Teams parses assignment JSON and ITBAggregatedLMSProvider merges according to independent toggles")
    func teamsAssignmentsAndAggregatedITBProvider() async throws {
        let teamsJSON = """
        {
          "value": [
            {
              "id": "asgn-01",
              "displayName": "Laporan Praktikum Jarkom",
              "className": "IF3130 Jaringan Komputer",
              "courseCode": "IF3130",
              "dueDateTime": "2026-12-19T16:59:00Z",
              "submissions": [{"status": "working"}],
              "webUrl": "https://teams.microsoft.com/l/entity/asgn-01"
            },
            {
              "id": "asgn-02",
              "displayName": "Quiz Routing",
              "className": "IF3130 Jaringan Komputer",
              "dueDateTime": "2026-12-17T10:00:00.000Z",
              "status": "returned"
            }
          ]
        }
        """

        let parsedTeams = try TeamsAssignmentsProvider.parseAssignmentsJSON(Data(teamsJSON.utf8))
        #expect(parsedTeams.count == 2)
        #expect(parsedTeams[0].title == "Laporan Praktikum Jarkom")
        #expect(parsedTeams[0].submissionStatus == .draft)
        #expect(parsedTeams[1].title == "Quiz Routing")
        #expect(parsedTeams[1].submissionStatus == .graded)

        let suiteName = "com.lumilite.tests.itb.agg.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        defer { ud.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-itb-agg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let cache = ITBLMSOfflineCache(directoryURL: tempDir)

        let fakeJWT = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMzUyMjAwMSJ9.sig999"
        let edunexEngine = MockWebSyncEngine { _ in
            EphemeralWebSyncResult(localStorageValue: #"{"accessToken":"\#(fakeJWT)"}"#)
        }
        let edunexTransport = MockHTTPTransport { req in
            let u = req.url?.absoluteString ?? ""
            if u.contains("/login/me") {
                return (Data(#"{"id":1,"name":"Rina","code":"13522001"}"#.utf8), 200, [:])
            }
            if u.contains("/course/presences/list") {
                return (Data(#"[{"course_id":10,"course_code":"IF3110","courses_name":"Web","class_id":1,"class_name":"01","semester":1,"year":2026}]"#.utf8), 200, [:])
            }
            if u.contains("/course/tasks") {
                return (Data(#"{"meta":{"total":1},"data":[{"id":1,"attributes":{"name":"Edunex Task 1","end_at":"2026-12-18T23:59:00+07:00","open_status":"open","show_score":0,"files":[],"answers":[]}}]}"#.utf8), 200, [:])
            }
            return (Data(#"{"data":[]}"#.utf8), 200, [:])
        }

        let teamsEngine = MockWebSyncEngine { _ in
            EphemeralWebSyncResult(interceptedPayloads: ["/education/me/assignments": teamsJSON])
        }

        let edunex = EdunexITBProvider(
            syncEngine: edunexEngine,
            credentialStore: InMemoryScheduleCredentialStore(),
            cache: cache,
            transport: edunexTransport
        )
        let teams = TeamsAssignmentsProvider(
            syncEngine: teamsEngine,
            cache: cache,
            userDefaults: ud,
            defaultEnabled: true
        )

        let aggregated = ITBAggregatedLMSProvider(edunex: edunex, teams: teams, userDefaults: ud)
        try await aggregated.connect()

        #expect(aggregated.deadlines.count == 3)
        #expect(aggregated.connectionState == .connected(accountLabel: "Edunex · Teams"))

        // Disabling Teams hides Teams deadlines immediately without touching Edunex
        aggregated.isTeamsEnabled = false
        #expect(aggregated.deadlines.count == 1)
        #expect(aggregated.deadlines[0].title == "Edunex Task 1")
        #expect(aggregated.connectionState == .connected(accountLabel: "Edunex"))

        // Re-enabling Teams restores merged view
        aggregated.isTeamsEnabled = true
        #expect(aggregated.deadlines.count == 3)
    }

    // MARK: - 6. EphemeralWebSyncEngine Teardown Verification

    @Test("EphemeralWebSyncEngine destroys WKWebView, detaches handlers, and releases references on completion & cancel")
    func ephemeralWebSyncEngineTeardown() async throws {
        let engine = EphemeralWebSyncEngine(presentsWindow: false)
        let request = EphemeralWebSyncRequest(
            title: "Teardown Test",
            startURL: URL(string: "about:blank")!,
            userScripts: [
                EphemeralUserScript(source: "window.__testFlag = true;", injectionTime: .atDocumentStart)
            ],
            timeout: 30
        )

        // Path A: Completion teardown
        weak var weakWebViewAfterComplete: WKWebView?
        autoreleasepool {
            engine.startSessionForTesting(request: request)
            weakWebViewAfterComplete = engine.activeWebViewForTesting
            #expect(weakWebViewAfterComplete != nil)
            #expect(engine.isActive == true)
            #expect(engine.hasWebViewReference == true)
            #expect(engine.registeredHandlerCount == 1)

            engine.completeSessionForTesting(result: EphemeralWebSyncResult())
        }

        #expect(engine.isActive == false)
        #expect(engine.hasWebViewReference == false)
        #expect(engine.hasWindowReference == false)
        #expect(engine.registeredHandlerCount == 0)
        #expect(engine.teardownCount == 1)
        #expect(weakWebViewAfterComplete == nil)

        // Path B: Cancellation teardown
        weak var weakWebViewAfterCancel: WKWebView?
        autoreleasepool {
            engine.startSessionForTesting(request: request)
            weakWebViewAfterCancel = engine.activeWebViewForTesting
            #expect(weakWebViewAfterCancel != nil)
            #expect(engine.isActive == true)

            engine.cancel()
        }

        #expect(engine.isActive == false)
        #expect(engine.hasWebViewReference == false)
        #expect(engine.hasWindowReference == false)
        #expect(engine.registeredHandlerCount == 0)
        #expect(engine.teardownCount == 2)
        #expect(weakWebViewAfterCancel == nil)
    }

    // MARK: - 7. Official Campus Logo Assets Test

    @Test("Official campus logos (UI, UGM, ITB) exist in Resources/CampusLogos/ and decode as crisp PNGs")
    func campusLogoAssetsLoadCleanly() throws {
        let resolver = CampusLogoAssetResolver()
        for campusID in ["ui", "ugm", "itb"] {
            let url = try #require(resolver.resolveURL(for: campusID), "Missing logo URL for \(campusID)")
            #expect(FileManager.default.fileExists(atPath: url.path))

            let image = try #require(resolver.image(for: campusID), "Failed to decode NSImage for \(campusID)")
            let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(cgImage.width >= 128)
            #expect(cgImage.height >= 128)
        }

        #expect(resolver.resolveURL(for: "unknown-campus") == nil)
        #expect(resolver.image(for: "unknown-campus") == nil)
    }

    // MARK: - 8. SIMASTER Diagnostics, Generalized Table Parsing & Weekly Empty State

    @Test("SIMASTER parseScheduleHTMLWithDiagnostics handles 8-col dot index, 6-col packed cells, and safe diagnostics")
    func simasterDiagnosticsAndGeneralizedParsing() {
        let html = """
        <meta name="lumi-semester" content="Gasal 2026/2027 - 2249123456">
        <table class="table">
          <tbody>
            <tr>
              <td>1.</td>
              <td>MII-2101</td>
              <td>Algoritma</td>
              <td>3</td>
              <td>A</td>
              <td>1</td>
              <td>Dr. Ani</td>
              <td>Senin, 07:30 - 09:10 Ruang S2.104<br/>Kamis, 13:00 - 14:40 Ruang S2.201</td>
            </tr>
            <tr>
              <td>2</td>
              <td>MII-2102 Strukdat</td>
              <td>Dr. Budi</td>
              <td><ul><li>Selasa, 10:00 - 11:40 Ruang Lab 1</li></ul></td>
            </tr>
          </tbody>
        </table>
        """

        let parsed = SimasterUGMProvider.parseScheduleHTMLWithDiagnostics(html, usedContentEndpoint: true)
        #expect(parsed.sessions.count == 3)
        #expect(parsed.diagnostics.tableCount == 1)
        #expect(parsed.diagnostics.rowCount == 2)
        #expect(parsed.diagnostics.parsedSessionCount == 3)
        #expect(parsed.diagnostics.usedContentEndpoint == true)
        #expect(parsed.diagnostics.semesterLabel == "Gasal 2026/2027 -")

        let emptyHTML = """
        <table class="table">
          <tbody><tr><td colspan="8" class="dataTables_empty">Tidak ada jadwal kuliah.</td></tr></tbody>
        </table>
        """
        let emptyParsed = SimasterUGMProvider.parseScheduleHTMLWithDiagnostics(emptyHTML, usedContentEndpoint: true)
        #expect(emptyParsed.sessions.isEmpty)
        #expect(emptyParsed.diagnostics.tableCount == 1)
        #expect(emptyParsed.diagnostics.rowCount == 1)
        #expect(emptyParsed.diagnostics.parsedSessionCount == 0)

        let script = SimasterUGMProvider.navigationAndRecoveryScript()
        #expect(script.contains("hasValidScheduleRows(detail)"))
        #expect(script.contains("dataTables_empty"))
    }

    @Test("WeeklyScheduleDisplayState keeps weekly switcher and sync action accessible when 0 classes")
    func weeklyScheduleDisplayStateAtZeroClasses() {
        let diag = ScheduleParseDiagnostics(
            tableCount: 1,
            rowCount: 1,
            parsedSessionCount: 0,
            semesterLabel: "Gasal 2026/2027",
            usedContentEndpoint: true
        )
        var state = WeeklyScheduleDisplayState(
            scope: .today,
            todayWeekday: 3,
            sessions: [],
            isSynced: true,
            lastSyncedAt: Date(),
            campusName: "UGM",
            providerName: "SIMASTER",
            diagnostics: diag
        )

        #expect(state.showsWeeklySwitcher == true)
        #expect(state.showsSyncNowAction == true)
        #expect(state.availableWeekdays == [2, 3, 4, 5, 6, 7])
        #expect(state.filteredSessions.isEmpty)
        #expect(state.statusSummaryText(isID: true) == "UGM · SIMASTER · Gasal 2026/2027")
        #expect(state.diagnosticsSummaryText(isID: true) == "1 tabel · 1 baris")

        state.selectScope(.week)
        #expect(state.scope == .week)
        #expect(state.selectedWeekday == nil)

        state.selectWeekday(5)
        #expect(state.scope == .today)
        #expect(state.selectedWeekday == 5)
    }
}
