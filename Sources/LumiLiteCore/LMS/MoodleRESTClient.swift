import Foundation

public protocol URLDataTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: URLDataTransport {}

public enum MoodleClientError: LocalizedError, Equatable, Sendable {
    case invalidCredentials(String)
    case ssoTokenUnsupported(String)
    case invalidToken(String)
    case moodleError(code: String, message: String)
    case networkError(String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCredentials(let msg): return msg
        case .ssoTokenUnsupported(let msg): return msg
        case .invalidToken(let msg): return msg
        case .moodleError(_, let msg): return msg
        case .networkError(let msg): return msg
        case .decodingError(let msg): return msg
        }
    }

    public var suggestsSecurityKeyFallback: Bool {
        if case .ssoTokenUnsupported = self { return true }
        return false
    }
}

public struct MoodleSiteInfo: Equatable, Sendable {
    public let userId: Int
    public let username: String
    public let fullName: String
    public let firstName: String?
    public let siteName: String

    public init(
        userId: Int,
        username: String,
        fullName: String,
        firstName: String? = nil,
        siteName: String = ""
    ) {
        self.userId = userId
        self.username = username
        self.fullName = fullName
        self.firstName = firstName
        self.siteName = siteName
    }
}

public struct MoodleCourse: Equatable, Sendable {
    public let id: Int
    public let shortName: String
    public let fullName: String

    public init(id: Int, shortName: String, fullName: String) {
        self.id = id
        self.shortName = shortName
        self.fullName = fullName
    }
}

public struct MoodleActionEvent: Equatable, Sendable {
    public let id: Int
    public let instanceId: Int?
    public let moduleName: String
    public let name: String
    public let dueDate: Date
    public let courseId: Int?
    public let courseShortName: String
    public let courseFullName: String
    public let url: URL?

    public init(
        id: Int,
        instanceId: Int?,
        moduleName: String,
        name: String,
        dueDate: Date,
        courseId: Int?,
        courseShortName: String,
        courseFullName: String,
        url: URL?
    ) {
        self.id = id
        self.instanceId = instanceId
        self.moduleName = moduleName
        self.name = name
        self.dueDate = dueDate
        self.courseId = courseId
        self.courseShortName = courseShortName
        self.courseFullName = courseFullName
        self.url = url
    }
}

public struct MoodleAssignment: Equatable, Sendable {
    public let id: Int
    public let cmid: Int?
    public let courseId: Int
    public let courseShortName: String
    public let courseFullName: String
    public let name: String
    public let dueDate: Date?

    public init(
        id: Int,
        cmid: Int?,
        courseId: Int,
        courseShortName: String,
        courseFullName: String,
        name: String,
        dueDate: Date?
    ) {
        self.id = id
        self.cmid = cmid
        self.courseId = courseId
        self.courseShortName = courseShortName
        self.courseFullName = courseFullName
        self.name = name
        self.dueDate = dueDate
    }
}

public struct MoodleQuiz: Equatable, Sendable {
    public let id: Int
    public let cmid: Int?
    public let courseId: Int
    public let name: String
    public let timeClose: Date?

    public init(
        id: Int,
        cmid: Int?,
        courseId: Int,
        name: String,
        timeClose: Date?
    ) {
        self.id = id
        self.cmid = cmid
        self.courseId = courseId
        self.name = name
        self.timeClose = timeClose
    }
}

/// Shared Moodle Web Services REST client used by both SCELE UI and eLOK UGM.
public struct MoodleRESTClient: Sendable {
    public let baseURL: URL
    public let campus: CampusProfile
    public let serviceName: String
    private let transport: any URLDataTransport

    public init(
        baseURL: URL,
        campus: CampusProfile,
        serviceName: String = "moodle_mobile_app",
        transport: any URLDataTransport = URLSession.shared
    ) {
        self.baseURL = baseURL
        self.campus = campus
        self.serviceName = serviceName
        self.transport = transport
    }

    // MARK: - Auth & REST Calls

    public func authenticateWithCredentials(username: String, password: String) async throws -> String {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, !password.isEmpty else {
            throw MoodleClientError.invalidCredentials("Enter both username and password.")
        }

        let endpoint = baseURL.appendingPathComponent("login/token.php")
        let data = try await postForm(
            to: endpoint,
            fields: [
                ("username", trimmedUser),
                ("password", password),
                ("service", serviceName)
            ]
        )
        return try Self.parseTokenResponse(data, campus: campus)
    }

    public func fetchSiteInfo(token: String) async throws -> MoodleSiteInfo {
        let data = try await callWS(token: token, function: "core_webservice_get_site_info", params: [])
        return try Self.parseSiteInfo(data)
    }

    public func fetchActiveCourses(token: String, userId: Int) async throws -> [MoodleCourse] {
        if let timelineData = try? await callWS(
            token: token,
            function: "core_course_get_enrolled_courses_by_timeline_classification",
            params: [("classification", "inprogress")]
        ), let courses = try? Self.parseCourses(timelineData), !courses.isEmpty {
            return courses
        }

        let fallbackData = try await callWS(
            token: token,
            function: "core_enrol_get_users_courses",
            params: [("userid", String(userId))]
        )
        return try Self.parseCourses(fallbackData)
    }

    public func fetchActionEvents(token: String, now: Date = Date()) async throws -> [MoodleActionEvent] {
        let fromEpoch = Int(now.addingTimeInterval(-7 * 86_400).timeIntervalSince1970)
        let toEpoch = Int(now.addingTimeInterval(21 * 86_400).timeIntervalSince1970)

        var allEvents: [MoodleActionEvent] = []
        var afterEventId: Int? = nil

        for _ in 0..<4 {
            var params: [(String, String)] = [
                ("timesortfrom", String(fromEpoch)),
                ("timesortto", String(toEpoch)),
                ("limitnum", "50")
            ]
            if let afterEventId {
                params.append(("aftereventid", String(afterEventId)))
            }

            let data = try await callWS(
                token: token,
                function: "core_calendar_get_action_events_by_timesort",
                params: params
            )
            let page = try Self.parseActionEvents(data)
            allEvents.append(contentsOf: page.events)

            if let lastId = page.lastId, page.events.count >= 50 {
                afterEventId = lastId
            } else {
                break
            }
        }
        return allEvents
    }

    public func fetchAssignments(token: String, courseIds: [Int]) async throws -> [MoodleAssignment] {
        guard !courseIds.isEmpty else { return [] }
        let params = courseIds.enumerated().map { idx, cid in ("courseids[\(idx)]", String(cid)) }
        let data = try await callWS(token: token, function: "mod_assign_get_assignments", params: params)
        return try Self.parseAssignments(data)
    }

    public func fetchQuizzes(token: String, courseIds: [Int]) async throws -> [MoodleQuiz] {
        guard !courseIds.isEmpty else { return [] }
        let params = courseIds.enumerated().map { idx, cid in ("courseids[\(idx)]", String(cid)) }
        let data = try await callWS(token: token, function: "mod_quiz_get_quizzes_by_courses", params: params)
        return try Self.parseQuizzes(data)
    }

    public func fetchSubmissionStatus(token: String, assignId: Int) async throws -> AcademicSubmissionStatus {
        let data = try await callWS(
            token: token,
            function: "mod_assign_get_submission_status",
            params: [("assignid", String(assignId))]
        )
        return try Self.parseSubmissionStatus(data)
    }

    public func fetchAllDeadlines(token: String, userId: Int, now: Date = Date()) async throws -> [AcademicDeadline] {
        let courses = (try? await fetchActiveCourses(token: token, userId: userId)) ?? []
        let events = (try? await fetchActionEvents(token: token, now: now)) ?? []
        let courseIds = courses.map(\.id)
        let assignments = (try? await fetchAssignments(token: token, courseIds: courseIds)) ?? []
        let quizzes = (try? await fetchQuizzes(token: token, courseIds: courseIds)) ?? []

        // Collect candidate assignment IDs within [-7d, +14d] to enrich submission status without spamming the LMS.
        let windowStart = now.addingTimeInterval(-7 * 86_400)
        let windowEnd = now.addingTimeInterval(14 * 86_400)
        var assignIdsToCheck: [Int] = []
        var seenAssignIds = Set<Int>()

        for assign in assignments {
            if let due = assign.dueDate, due >= windowStart, due <= windowEnd, seenAssignIds.insert(assign.id).inserted {
                assignIdsToCheck.append(assign.id)
            }
        }
        for event in events where event.moduleName == "assign" {
            if let inst = event.instanceId, event.dueDate >= windowStart, event.dueDate <= windowEnd, seenAssignIds.insert(inst).inserted {
                assignIdsToCheck.append(inst)
            }
        }

        var statuses: [Int: AcademicSubmissionStatus] = [:]
        for assignId in assignIdsToCheck.prefix(12) {
            if let status = try? await fetchSubmissionStatus(token: token, assignId: assignId) {
                statuses[assignId] = status
            }
        }

        return Self.mergeDeadlines(
            campus: campus,
            baseURL: baseURL,
            courses: courses,
            events: events,
            assignments: assignments,
            quizzes: quizzes,
            submissionStatuses: statuses,
            now: now
        )
    }

    // MARK: - Transport Helpers

    func callWS(token: String, function: String, params: [(String, String)]) async throws -> Data {
        let endpoint = baseURL.appendingPathComponent("webservice/rest/server.php")
        var fields: [(String, String)] = [
            ("wstoken", token),
            ("wsfunction", function),
            ("moodlewsrestformat", "json")
        ]
        fields.append(contentsOf: params)
        let data = try await postForm(to: endpoint, fields: fields)
        try Self.throwIfMoodleException(data)
        return data
    }

    private func postForm(to url: URL, fields: [(String, String)]) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.httpBody = Self.formEncode(fields).data(using: .utf8)

        do {
            let (data, response) = try await transport.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw MoodleClientError.networkError("Server returned HTTP \(http.statusCode).")
            }
            return data
        } catch let err as MoodleClientError {
            throw err
        } catch {
            if SocialError.isCancellation(error) {
                throw CancellationError()
            }
            throw MoodleClientError.networkError(error.localizedDescription)
        }
    }

    private static func formEncode(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        return fields.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }

    // MARK: - Pure Parsers (Unit-Testable)

    public static func parseTokenResponse(_ data: Data, campus: CampusProfile) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if text.lowercased().contains("<html") || text.lowercased().contains("cas") {
                throw MoodleClientError.ssoTokenUnsupported(
                    "\(campus.lmsName) redirected login to campus SSO. Paste your Moodle Security Key instead."
                )
            }
            throw MoodleClientError.decodingError("Unexpected response from \(campus.lmsName) token endpoint.")
        }

        if let token = object["token"] as? String, !token.isEmpty {
            return token
        }

        let code = (object["errorcode"] as? String ?? "").lowercased()
        let message = (object["error"] as? String)
            ?? (object["message"] as? String)
            ?? "Unable to sign in to \(campus.lmsName)."

        let ssoErrorCodes: Set<String> = [
            "cannotcreatetoken",
            "websvcdenied",
            "enablewsdescription",
            "requirecorrectaccess",
            "servicenotavailable",
            "auth_cas_cannot_login"
        ]
        if ssoErrorCodes.contains(code) || message.lowercased().contains("sso") || message.lowercased().contains("cas") {
            throw MoodleClientError.ssoTokenUnsupported(
                "\(campus.lmsName) does not allow direct password tokens for this account (\(code.isEmpty ? "SSO policy" : code)). Use the Security Key tab instead."
            )
        }
        if code == "invalidlogin" {
            throw MoodleClientError.ssoTokenUnsupported(
                "Sign-in rejected by \(campus.lmsName). Check your password, or if your account is SSO-only, use the Security Key tab."
            )
        }
        throw MoodleClientError.moodleError(code: code, message: message)
    }

    public static func throwIfMoodleException(_ data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exception = object["exception"] as? String, !exception.isEmpty else {
            return
        }
        let code = (object["errorcode"] as? String ?? "").lowercased()
        let message = (object["message"] as? String) ?? "Moodle Web Services error."
        if code == "invalidtoken" || code == "accessexception" || code == "requireloginerror" {
            throw MoodleClientError.invalidToken("Your \(code == "invalidtoken" ? "token is invalid or expired" : message). Please reconnect.")
        }
        throw MoodleClientError.moodleError(code: code, message: message)
    }

    public static func parseSiteInfo(_ data: Data) throws -> MoodleSiteInfo {
        try throwIfMoodleException(data)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let userId = (object["userid"] as? NSNumber)?.intValue else {
            throw MoodleClientError.decodingError("Invalid Moodle site info payload.")
        }
        let username = object["username"] as? String ?? ""
        let fullName = object["fullname"] as? String ?? username
        let firstName = object["firstname"] as? String
        let siteName = object["sitename"] as? String ?? ""
        return MoodleSiteInfo(
            userId: userId,
            username: username,
            fullName: fullName,
            firstName: firstName,
            siteName: siteName
        )
    }

    public static func parseCourses(_ data: Data) throws -> [MoodleCourse] {
        try throwIfMoodleException(data)
        let rawList: [[String: Any]]
        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let arr = dict["courses"] as? [[String: Any]] {
            rawList = arr
        } else if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            rawList = arr
        } else {
            throw MoodleClientError.decodingError("Invalid Moodle courses payload.")
        }

        return rawList.compactMap { item in
            guard let id = (item["id"] as? NSNumber)?.intValue else { return nil }
            let shortName = (item["shortname"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fullName = (item["fullname"] as? String ?? shortName).trimmingCharacters(in: .whitespacesAndNewlines)
            return MoodleCourse(id: id, shortName: shortName, fullName: fullName)
        }
    }

    public static func parseActionEvents(_ data: Data) throws -> (events: [MoodleActionEvent], lastId: Int?) {
        try throwIfMoodleException(data)
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawEvents = dict["events"] as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid Moodle action events payload.")
        }

        let lastId = (dict["lastid"] as? NSNumber)?.intValue
        let events: [MoodleActionEvent] = rawEvents.compactMap { ev in
            guard let id = (ev["id"] as? NSNumber)?.intValue,
                  let name = ev["name"] as? String,
                  let ts = (ev["timesort"] as? NSNumber)?.doubleValue ?? (ev["timestart"] as? NSNumber)?.doubleValue else {
                return nil
            }
            let moduleName = (ev["modulename"] as? String ?? "").lowercased()
            let instanceId = (ev["instance"] as? NSNumber)?.intValue
            let courseDict = ev["course"] as? [String: Any]
            let courseId = (courseDict?["id"] as? NSNumber)?.intValue
            let courseShort = courseDict?["shortname"] as? String ?? ""
            let courseFull = courseDict?["fullname"] as? String ?? courseShort
            let actionURLStr = (ev["action"] as? [String: Any])?["url"] as? String ?? (ev["url"] as? String)
            let url = actionURLStr.flatMap { URL(string: $0) }

            return MoodleActionEvent(
                id: id,
                instanceId: instanceId,
                moduleName: moduleName,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                dueDate: Date(timeIntervalSince1970: ts),
                courseId: courseId,
                courseShortName: courseShort,
                courseFullName: courseFull,
                url: url
            )
        }
        return (events, lastId)
    }

    public static func parseAssignments(_ data: Data) throws -> [MoodleAssignment] {
        try throwIfMoodleException(data)
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let courses = dict["courses"] as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid Moodle assignments payload.")
        }

        var results: [MoodleAssignment] = []
        for course in courses {
            let courseId = (course["id"] as? NSNumber)?.intValue ?? 0
            let shortName = course["shortname"] as? String ?? ""
            let fullName = course["fullname"] as? String ?? shortName
            guard let assigns = course["assignments"] as? [[String: Any]] else { continue }

            for item in assigns {
                guard let id = (item["id"] as? NSNumber)?.intValue,
                      let name = item["name"] as? String else { continue }
                let cmid = (item["cmid"] as? NSNumber)?.intValue
                let dueEpoch = (item["duedate"] as? NSNumber)?.doubleValue ?? 0
                let dueDate = dueEpoch > 0 ? Date(timeIntervalSince1970: dueEpoch) : nil
                results.append(
                    MoodleAssignment(
                        id: id,
                        cmid: cmid,
                        courseId: courseId,
                        courseShortName: shortName,
                        courseFullName: fullName,
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        dueDate: dueDate
                    )
                )
            }
        }
        return results
    }

    public static func parseQuizzes(_ data: Data) throws -> [MoodleQuiz] {
        try throwIfMoodleException(data)
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let quizzes = dict["quizzes"] as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid Moodle quizzes payload.")
        }

        return quizzes.compactMap { item in
            guard let id = (item["id"] as? NSNumber)?.intValue,
                  let name = item["name"] as? String else { return nil }
            let courseId = (item["course"] as? NSNumber)?.intValue ?? 0
            let cmid = (item["coursemodule"] as? NSNumber)?.intValue
            let closeEpoch = (item["timeclose"] as? NSNumber)?.doubleValue ?? 0
            let timeClose = closeEpoch > 0 ? Date(timeIntervalSince1970: closeEpoch) : nil
            return MoodleQuiz(
                id: id,
                cmid: cmid,
                courseId: courseId,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                timeClose: timeClose
            )
        }
    }

    public static func parseSubmissionStatus(_ data: Data) throws -> AcademicSubmissionStatus {
        try throwIfMoodleException(data)
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MoodleClientError.decodingError("Invalid Moodle submission status payload.")
        }
        let lastAttempt = dict["lastattempt"] as? [String: Any]
        if let gradingStatus = (lastAttempt?["gradingstatus"] as? String)?.lowercased(),
           gradingStatus == "graded" {
            return .graded
        }

        let teamStatus = ((lastAttempt?["teamsubmission"] as? [String: Any])?["status"] as? String)?.lowercased()
        let subStatus = ((lastAttempt?["submission"] as? [String: Any])?["status"] as? String)?.lowercased()
        switch teamStatus ?? subStatus ?? "" {
        case "submitted":
            return .submitted
        case "draft":
            return .draft
        default:
            return .notSubmitted
        }
    }

    public static func mergeDeadlines(
        campus: CampusProfile,
        baseURL: URL,
        courses: [MoodleCourse],
        events: [MoodleActionEvent],
        assignments: [MoodleAssignment],
        quizzes: [MoodleQuiz] = [],
        submissionStatuses: [Int: AcademicSubmissionStatus],
        now: Date = Date()
    ) -> [AcademicDeadline] {
        let courseLookup = Dictionary(uniqueKeysWithValues: courses.map { ($0.id, $0) })
        let cutoffPast = now.addingTimeInterval(-7 * 86_400)
        var byKey: [String: AcademicDeadline] = [:]

        // 1. Add assignments from mod_assign_get_assignments first (authoritative assign ID & cmid URL)
        for assign in assignments {
            guard let dueDate = assign.dueDate, dueDate >= cutoffPast else { continue }
            let key = "assign-\(assign.id)"
            let course = courseLookup[assign.courseId]
            let code = assign.courseShortName.isEmpty ? (course?.shortName ?? "") : assign.courseShortName
            let name = assign.courseFullName.isEmpty ? (course?.fullName ?? code) : assign.courseFullName
            let status = submissionStatuses[assign.id] ?? .notSubmitted
            let url: URL? = assign.cmid.map {
                baseURL.appendingPathComponent("mod/assign/view.php").appendingQueryItem(name: "id", value: String($0))
            }
            byKey[key] = AcademicDeadline(
                id: key,
                campus: campus,
                courseCode: code,
                courseName: name,
                title: assign.name,
                dueDate: dueDate,
                submissionStatus: status,
                sourceURL: url
            )
        }

        // 1b. Add quizzes from mod_quiz_get_quizzes_by_courses (authoritative quiz ID & cmid URL)
        for quiz in quizzes {
            guard let dueDate = quiz.timeClose, dueDate >= cutoffPast else { continue }
            let key = "quiz-\(quiz.id)"
            let course = courseLookup[quiz.courseId]
            let code = course?.shortName ?? ""
            let name = course?.fullName ?? code
            let url: URL? = quiz.cmid.map {
                baseURL.appendingPathComponent("mod/quiz/view.php").appendingQueryItem(name: "id", value: String($0))
            }
            byKey[key] = AcademicDeadline(
                id: key,
                campus: campus,
                courseCode: code,
                courseName: name,
                title: quiz.name,
                dueDate: dueDate,
                submissionStatus: .notSubmitted,
                sourceURL: url
            )
        }

        // 2. Merge calendar action events (deduplicating assign & quiz events by instanceId)
        for event in events {
            guard event.dueDate >= cutoffPast else { continue }
            let key: String
            let status: AcademicSubmissionStatus
            if event.moduleName == "assign", let inst = event.instanceId {
                key = "assign-\(inst)"
                status = submissionStatuses[inst] ?? byKey[key]?.submissionStatus ?? .notSubmitted
            } else if event.moduleName == "quiz", let inst = event.instanceId {
                key = "quiz-\(inst)"
                status = byKey[key]?.submissionStatus ?? .notSubmitted
            } else {
                key = "event-\(event.id)"
                status = .notSubmitted
            }

            if let existing = byKey[key] {
                // Keep authoritative assignment entry, only fill missing URL if event has one
                if existing.sourceURL == nil, let evURL = event.url {
                    byKey[key] = AcademicDeadline(
                        id: existing.id,
                        campus: existing.campus,
                        courseCode: existing.courseCode,
                        courseName: existing.courseName,
                        title: existing.title,
                        dueDate: existing.dueDate,
                        submissionStatus: existing.submissionStatus,
                        sourceURL: evURL
                    )
                }
            } else {
                let course = event.courseId.flatMap { courseLookup[$0] }
                let code = event.courseShortName.isEmpty ? (course?.shortName ?? "") : event.courseShortName
                let name = event.courseFullName.isEmpty ? (course?.fullName ?? code) : event.courseFullName
                byKey[key] = AcademicDeadline(
                    id: key,
                    campus: campus,
                    courseCode: code,
                    courseName: name,
                    title: event.name,
                    dueDate: event.dueDate,
                    submissionStatus: status,
                    sourceURL: event.url
                )
            }
        }

        // 3. Sort by urgency: unsubmitted overdue/upcoming first chronologically, submitted/graded last.
        return byKey.values.sorted { lhs, rhs in
            if lhs.isSubmitted != rhs.isSubmitted {
                return !lhs.isSubmitted
            }
            if lhs.dueDate != rhs.dueDate {
                return lhs.dueDate < rhs.dueDate
            }
            return lhs.title < rhs.title
        }
    }
}

private extension URL {
    func appendingQueryItem(name: String, value: String) -> URL {
        guard var comps = URLComponents(url: self, resolvingAgainstBaseURL: false) else {
            return self
        }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: name, value: value))
        comps.queryItems = items
        return comps.url ?? self
    }
}
