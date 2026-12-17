import Foundation

// MARK: - Models

/// Which Moodle-based LMS a piece of campus data came from.
public enum CampusExtrasSource: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case scele
    case emas3
    case elok

    public var displayName: String {
        switch self {
        case .scele: return "SCELE"
        case .emas3: return "EMAS 3"
        case .elok: return "eLOK"
        }
    }

    public var baseURL: URL {
        switch self {
        case .scele: return MoodleDashboardAJAXSource.sceleUI.baseURL
        case .emas3: return MoodleDashboardAJAXSource.emas3UI.baseURL
        case .elok: return MoodleDashboardAJAXSource.elokUGM.baseURL
        }
    }

    public var notificationsURL: URL {
        baseURL.appendingPathComponent("message/output/popup/notifications.php")
    }

    public init?(ajaxSource: MoodleDashboardAJAXSource) {
        switch ajaxSource {
        case .sceleUI: self = .scele
        case .emas3UI: self = .emas3
        case .elokUGM: self = .elok
        }
    }
}

public struct CampusCourseRef: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let shortName: String
    public let fullName: String

    public init(id: Int, shortName: String, fullName: String) {
        self.id = id
        self.shortName = shortName
        self.fullName = fullName
    }

    public var identityKey: String { CourseIdentity.key(code: shortName, name: fullName) }
}

public struct CampusNotification: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let source: CampusExtrasSource
    public let subject: String
    public let text: String
    public let createdAt: Date
    public let isReadOnServer: Bool
    public let url: URL?

    public init(id: String, source: CampusExtrasSource, subject: String, text: String, createdAt: Date, isReadOnServer: Bool, url: URL?) {
        self.id = id
        self.source = source
        self.subject = subject
        self.text = text
        self.createdAt = createdAt
        self.isReadOnServer = isReadOnServer
        self.url = url
    }
}

/// "New on course pages": modules changed since the last sync (`core_course_get_updates_since`).
public struct CampusFreshMaterial: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let source: CampusExtrasSource
    public let course: CampusCourseRef
    public let moduleIDs: [Int]
    public let url: URL?
    public let detectedAt: Date

    public init(id: String, source: CampusExtrasSource, course: CampusCourseRef, moduleIDs: [Int], url: URL?, detectedAt: Date) {
        self.id = id
        self.source = source
        self.course = course
        self.moduleIDs = moduleIDs
        self.url = url
        self.detectedAt = detectedAt
    }

    public var count: Int { moduleIDs.count }
}

public struct CampusGradeItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let source: CampusExtrasSource
    public let course: CampusCourseRef
    public let name: String
    public let value: String
    public let max: Double
    public let percentage: String
    public let weight: String
    public let range: String
    public let feedback: String
    public let gradedAt: Date?
    public let isCourseTotal: Bool
    public let url: URL?

    public init(
        id: String,
        source: CampusExtrasSource,
        course: CampusCourseRef,
        name: String,
        value: String,
        max: Double,
        percentage: String = "",
        weight: String = "",
        range: String = "",
        feedback: String = "",
        gradedAt: Date? = nil,
        isCourseTotal: Bool = false,
        url: URL? = nil
    ) {
        self.id = id
        self.source = source
        self.course = course
        self.name = name
        self.value = value
        self.max = max
        self.percentage = percentage
        self.weight = weight
        self.range = range
        self.feedback = feedback
        self.gradedAt = gradedAt
        self.isCourseTotal = isCourseTotal
        self.url = url
    }

    /// `85 / 100` when numeric, else the formatted grade (letter, scale) as-is.
    public var displayValue: String {
        if max > 0, value.range(of: #"^\d"#, options: .regularExpression) != nil {
            let maxText = max.rounded() == max ? String(Int(max)) : String(format: "%.2f", max)
            return "\(value) / \(maxText)"
        }
        return value
    }
}

public struct CampusForumPost: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let source: CampusExtrasSource
    public let course: CampusCourseRef
    public let forumName: String
    public let subject: String
    public let message: String
    public let author: String
    public let postedAt: Date
    public let replies: Int
    public let isAnnouncement: Bool
    public let dueDate: Date?
    public let url: URL?

    public init(
        id: String,
        source: CampusExtrasSource,
        course: CampusCourseRef,
        forumName: String,
        subject: String,
        message: String,
        author: String,
        postedAt: Date,
        replies: Int,
        isAnnouncement: Bool,
        dueDate: Date? = nil,
        url: URL?
    ) {
        self.id = id
        self.source = source
        self.course = course
        self.forumName = forumName
        self.subject = subject
        self.message = message
        self.author = author
        self.postedAt = postedAt
        self.replies = replies
        self.isAnnouncement = isAnnouncement
        self.dueDate = dueDate
        self.url = url
    }
}

/// Everything beyond deadlines that one Moodle LMS returned in a sync, cached offline.
public struct CampusExtrasSnapshot: Codable, Equatable, Sendable {
    public let source: CampusExtrasSource
    public var courses: [CampusCourseRef]
    public var notifications: [CampusNotification]
    public var fresh: [CampusFreshMaterial]
    public var grades: [CampusGradeItem]
    public var forumPosts: [CampusForumPost]
    /// Course identity key -> user teaches it (TA / teacher role).
    public var teachingByCourseKey: [String: Bool]
    public var syncedAt: Date
    /// Sections the LMS refused (e.g. web service function not enabled): shown as a quiet note.
    public var unavailableSections: [String]

    public init(
        source: CampusExtrasSource,
        courses: [CampusCourseRef] = [],
        notifications: [CampusNotification] = [],
        fresh: [CampusFreshMaterial] = [],
        grades: [CampusGradeItem] = [],
        forumPosts: [CampusForumPost] = [],
        teachingByCourseKey: [String: Bool] = [:],
        syncedAt: Date = Date(),
        unavailableSections: [String] = []
    ) {
        self.source = source
        self.courses = courses
        self.notifications = notifications
        self.fresh = fresh
        self.grades = grades
        self.forumPosts = forumPosts
        self.teachingByCourseKey = teachingByCourseKey
        self.syncedAt = syncedAt
        self.unavailableSections = unavailableSections
    }
}

// MARK: - TA role detection (Lumi `WG` / `GG`)

public enum TARoleDetector {
    private static let teachingPattern = #"teacher|manager|asisten|assistant|^ta$|tutor|grader|dosen|pengajar|lecturer|instructor"#

    /// A course is taught when any role looks like a teaching role, or when the user has roles
    /// there but none of them is `student`.
    public static func isTeaching(roleShortNames: [String]) -> Bool {
        let roles = roleShortNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        if roles.contains(where: { $0.range(of: teachingPattern, options: [.regularExpression, .caseInsensitive]) != nil }) {
            return true
        }
        return !roles.isEmpty && !roles.contains("student")
    }
}

// MARK: - Pure parsers (REST and AJAX share the Moodle external function JSON shapes)

public enum CampusExtrasParser {
    /// Update areas that do not mean "new material" (Lumi `aY`).
    public static let ignoredUpdateAreas: Set<String> = [
        "gradeitems", "grades", "submissions", "outcomes", "completion", "comments",
        "ratings", "tags", "discussions", "attempts", "entries", "responses"
    ]

    static func json(_ data: Data) throws -> Any {
        try MoodleRESTClient.throwIfMoodleException(data)
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw MoodleClientError.decodingError("Invalid Moodle JSON payload.")
        }
        if let dict = root as? [String: Any], (dict["error"] as? Bool) == true {
            throw MoodleClientError.decodingError("Moodle returned an error envelope.")
        }
        return root
    }

    static func plain(_ raw: Any?) -> String {
        guard let s = raw as? String, !s.isEmpty else { return "" }
        return CampusIDResolver.stripHTMLTags(s)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func int(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }

    static func double(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    /// `message_popup_get_popup_notifications`.
    public static func parseNotifications(_ data: Data, source: CampusExtrasSource) throws -> [CampusNotification] {
        guard let dict = try json(data) as? [String: Any], let rows = dict["notifications"] as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid notifications payload.")
        }
        return rows.compactMap { row -> CampusNotification? in
            guard let id = int(row["id"]) else { return nil }
            let subject = plain(row["subject"])
            let small = plain(row["smallmessage"])
            let text = small.isEmpty ? plain(row["fullmessage"]) : small
            let created = Date(timeIntervalSince1970: double(row["timecreated"]) ?? 0)
            let isRead = (row["read"] as? Bool) ?? ((double(row["timeread"]) ?? 0) > 0)
            let url = (row["contexturl"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) } ?? source.notificationsURL
            return CampusNotification(
                id: "\(source.rawValue):notif:\(id)",
                source: source,
                subject: subject.isEmpty ? text : subject,
                text: text,
                createdAt: created,
                isReadOnServer: isRead,
                url: url
            )
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    /// `core_course_get_updates_since` -> one fresh entry per course listing changed modules.
    public static func parseUpdatesSince(_ data: Data, course: CampusCourseRef, source: CampusExtrasSource, now: Date = Date()) throws -> CampusFreshMaterial? {
        guard let dict = try json(data) as? [String: Any], let instances = dict["instances"] as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid updates payload.")
        }
        var moduleIDs: [Int] = []
        for instance in instances {
            guard (instance["contextlevel"] as? String) == "module", let id = int(instance["id"]) else { continue }
            let updates = (instance["updates"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            if updates.contains(where: { !ignoredUpdateAreas.contains($0.lowercased()) }) {
                moduleIDs.append(id)
            }
        }
        guard !moduleIDs.isEmpty else { return nil }
        return CampusFreshMaterial(
            id: "\(source.rawValue):fresh:\(course.id)",
            source: source,
            course: course,
            moduleIDs: moduleIDs.sorted(),
            url: source.baseURL.appendingPathComponent("course/view.php").lumiQuery(name: "id", value: String(course.id)),
            detectedAt: now
        )
    }

    /// `gradereport_user_get_grade_items`: graded, visible `mod`/`manual` items plus the course total.
    public static func parseGradeItems(_ data: Data, course: CampusCourseRef, source: CampusExtrasSource) throws -> [CampusGradeItem] {
        guard let dict = try json(data) as? [String: Any], let userGrades = dict["usergrades"] as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid grade items payload.")
        }
        let items = userGrades.first?["gradeitems"] as? [[String: Any]] ?? []
        let reportURL = source.baseURL.appendingPathComponent("grade/report/user/index.php")
            .lumiQuery(name: "id", value: String(course.id))

        return items.compactMap { item -> CampusGradeItem? in
            let type = (item["itemtype"] as? String ?? "").lowercased()
            guard type == "mod" || type == "manual" || type == "course" else { return nil }
            if (item["gradeishidden"] as? Bool) == true { return nil }
            guard item["graderaw"] != nil, !(item["graderaw"] is NSNull) else { return nil }
            let formatted = (item["gradeformatted"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !formatted.isEmpty, formatted != "-" else { return nil }
            guard let itemID = int(item["id"]) else { return nil }

            let isTotal = type == "course"
            let name = isTotal ? "Course total" : (plain(item["itemname"]).isEmpty ? "Grade" : plain(item["itemname"]))
            let graded = double(item["gradedategraded"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            var url = reportURL
            if let module = item["itemmodule"] as? String, !module.isEmpty, let cmid = int(item["cmid"]) {
                url = source.baseURL.appendingPathComponent("mod/\(module)/view.php").lumiQuery(name: "id", value: String(cmid))
            }
            return CampusGradeItem(
                id: "\(source.rawValue):grade:\(course.id):\(itemID)",
                source: source,
                course: course,
                name: name,
                value: normalizeGrade(formatted),
                max: double(item["grademax"]) ?? 0,
                percentage: (item["percentageformatted"] as? String ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "-", with: ""),
                weight: (item["weightformatted"] as? String ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "-", with: ""),
                range: (item["rangeformatted"] as? String ?? "").trimmingCharacters(in: .whitespaces),
                feedback: plain(item["feedback"]),
                gradedAt: graded,
                isCourseTotal: isTotal,
                url: url
            )
        }
    }

    public static func normalizeGrade(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^\d+(\.\d+)?$"#, options: .regularExpression) != nil, let number = Double(trimmed) {
            return number.rounded() == number ? String(Int(number)) : String(number)
        }
        return trimmed
    }

    public struct ForumRef: Equatable, Sendable {
        public let id: Int
        public let courseID: Int
        public let name: String
        public let isNews: Bool
        public let dueDate: Date?
    }

    /// `mod_forum_get_forums_by_courses`.
    public static func parseForums(_ data: Data) throws -> [ForumRef] {
        guard let rows = try json(data) as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid forums payload.")
        }
        return rows.compactMap { row -> ForumRef? in
            guard let id = int(row["id"]), let course = int(row["course"]) else { return nil }
            let due = double(row["duedate"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            return ForumRef(id: id, courseID: course, name: plain(row["name"]), isNews: (row["type"] as? String) == "news", dueDate: due)
        }
    }

    /// `mod_forum_get_forum_discussions`: last 14 days, never the user's own posts.
    public static func parseDiscussions(
        _ data: Data,
        forum: ForumRef,
        course: CampusCourseRef,
        source: CampusExtrasSource,
        userID: Int?,
        now: Date = Date()
    ) throws -> [CampusForumPost] {
        guard let dict = try json(data) as? [String: Any], let rows = dict["discussions"] as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid discussions payload.")
        }
        let cutoff = now.addingTimeInterval(-14 * 86_400)
        return rows.compactMap { row -> CampusForumPost? in
            guard let discussion = int(row["discussion"]) ?? int(row["id"]) else { return nil }
            let created = Date(timeIntervalSince1970: double(row["created"]) ?? double(row["timemodified"]) ?? 0)
            if created < cutoff { return nil }
            if let userID, let author = int(row["userid"]), author == userID { return nil }
            let subject = plain(row["name"]).isEmpty ? plain(row["subject"]) : plain(row["name"])
            return CampusForumPost(
                id: "\(source.rawValue):forum:\(discussion)",
                source: source,
                course: course,
                forumName: forum.name,
                subject: subject,
                message: String(plain(row["message"]).prefix(2_000)),
                author: (row["userfullname"] as? String) ?? "",
                postedAt: created,
                replies: int(row["numreplies"]) ?? 0,
                isAnnouncement: forum.isNews,
                dueDate: forum.dueDate,
                url: source.baseURL.appendingPathComponent("mod/forum/discuss.php").lumiQuery(name: "d", value: String(discussion))
            )
        }
    }

    /// `core_user_get_course_user_profiles` -> role shortnames.
    public static func parseRoleShortNames(_ data: Data) throws -> [String] {
        guard let rows = try json(data) as? [[String: Any]] else {
            throw MoodleClientError.decodingError("Invalid course user profile payload.")
        }
        return (rows.first?["roles"] as? [[String: Any]] ?? []).compactMap { $0["shortname"] as? String }
    }

    // MARK: AJAX bundle (ephemeral SSO WebView)

    public static let ajaxBundleRootKey = "lumiCampusExtras"
    public static let ajaxPayloadKey = "moodle_campus_extras"

    /// Parses the bundle posted by `MoodleCampusExtrasScript` after the dashboard AJAX run:
    /// `{ lumiCampusExtras: { userid, enrolled, notifications, updates{cid}, grades{cid}, forums, discussions{fid}, roles{cid} } }`.
    /// Each section is independent: a refused section lands in `unavailableSections`.
    public static func parseAJAXBundle(_ data: Data, source: CampusExtrasSource, now: Date = Date()) throws -> CampusExtrasSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let bundle = root[ajaxBundleRootKey] as? [String: Any] else {
            throw MoodleClientError.decodingError("Missing campus extras bundle.")
        }
        func sub(_ value: Any?) -> Data? {
            guard let value, !(value is NSNull), JSONSerialization.isValidJSONObject(value) else { return nil }
            return try? JSONSerialization.data(withJSONObject: value)
        }

        let userID = int(bundle["userid"])
        var courses: [CampusCourseRef] = []
        if let enrolled = sub(bundle["enrolled"]), let parsed = try? MoodleRESTClient.parseCourses(enrolled) {
            courses = parsed.map { CampusCourseRef(id: $0.id, shortName: $0.shortName, fullName: $0.fullName) }
        }
        let byID = Dictionary(courses.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var snapshot = CampusExtrasSnapshot(source: source, courses: courses, syncedAt: now)
        var unavailable: [String] = []

        if let notifData = sub(bundle["notifications"]), let parsed = try? parseNotifications(notifData, source: source) {
            snapshot.notifications = parsed
        } else {
            unavailable.append("notifications")
        }

        var gotUpdates = false
        for (key, value) in bundle["updates"] as? [String: Any] ?? [:] {
            guard let cid = Int(key), let course = byID[cid], let d = sub(value) else { continue }
            do {
                let fresh = try parseUpdatesSince(d, course: course, source: source, now: now)
                gotUpdates = true
                if let fresh { snapshot.fresh.append(fresh) }
            } catch {
                continue
            }
        }
        if !gotUpdates && !(bundle["updates"] as? [String: Any] ?? [:]).isEmpty { unavailable.append("updates") }

        var gotGrades = false
        for (key, value) in bundle["grades"] as? [String: Any] ?? [:] {
            guard let cid = Int(key), let course = byID[cid], let d = sub(value) else { continue }
            if let items = try? parseGradeItems(d, course: course, source: source) {
                gotGrades = true
                snapshot.grades.append(contentsOf: items)
            }
        }
        if !gotGrades && !courses.isEmpty { unavailable.append("grades") }

        if let forumsData = sub(bundle["forums"]), let forums = try? parseForums(forumsData) {
            let discussions = bundle["discussions"] as? [String: Any] ?? [:]
            for forum in forums {
                guard let course = byID[forum.courseID], let d = sub(discussions[String(forum.id)]) else { continue }
                if let posts = try? parseDiscussions(d, forum: forum, course: course, source: source, userID: userID, now: now) {
                    snapshot.forumPosts.append(contentsOf: posts)
                }
            }
        } else if !courses.isEmpty {
            unavailable.append("forums")
        }

        for (key, value) in bundle["roles"] as? [String: Any] ?? [:] {
            guard let cid = Int(key), let course = byID[cid], let d = sub(value),
                  let roles = try? parseRoleShortNames(d) else { continue }
            let isTeaching = TARoleDetector.isTeaching(roleShortNames: roles)
            snapshot.teachingByCourseKey[course.identityKey] = isTeaching
            if !CourseIdentity.normalizedName(CourseIdentity.baseName(course.fullName)).isEmpty {
                snapshot.teachingByCourseKey[CourseIdentity.nameKey(course.fullName)] = isTeaching
            }
        }

        snapshot.forumPosts.sort { $0.postedAt > $1.postedAt }
        snapshot.fresh.sort { $0.course.fullName < $1.course.fullName }
        snapshot.unavailableSections = unavailable
        return snapshot
    }
}

// MARK: - REST fetcher (token mode)

public extension MoodleRESTClient {
    /// Pulls notifications, new materials, grades, forum posts and roles with a Moodle mobile token.
    /// Each call is independent; failures only mark that section unavailable.
    func fetchCampusExtras(
        token: String,
        userID: Int,
        source: CampusExtrasSource,
        updatesSince: Date?,
        maxCourses: Int = 12,
        now: Date = Date()
    ) async -> CampusExtrasSnapshot {
        let rawCourses = (try? await fetchActiveCourses(token: token, userId: userID)) ?? []
        let courses = rawCourses.prefix(maxCourses).map { CampusCourseRef(id: $0.id, shortName: $0.shortName, fullName: $0.fullName) }
        var snapshot = CampusExtrasSnapshot(source: source, courses: Array(courses), syncedAt: now)
        var unavailable: [String] = []

        if let data = try? await callWS(
            token: token,
            function: "message_popup_get_popup_notifications",
            params: [("useridto", String(userID)), ("newestfirst", "1"), ("limit", "25"), ("offset", "0")]
        ), let parsed = try? CampusExtrasParser.parseNotifications(data, source: source) {
            snapshot.notifications = parsed
        } else {
            unavailable.append("notifications")
        }

        let since = Int((updatesSince ?? now.addingTimeInterval(-7 * 86_400)).timeIntervalSince1970)
        var gradesOK = false
        for course in courses {
            if let data = try? await callWS(
                token: token,
                function: "core_course_get_updates_since",
                params: [("courseid", String(course.id)), ("since", String(since))]
            ), let fresh = try? CampusExtrasParser.parseUpdatesSince(data, course: course, source: source, now: now) {
                snapshot.fresh.append(fresh)
            }
            if let data = try? await callWS(
                token: token,
                function: "gradereport_user_get_grade_items",
                params: [("courseid", String(course.id)), ("userid", String(userID))]
            ), let items = try? CampusExtrasParser.parseGradeItems(data, course: course, source: source) {
                gradesOK = true
                snapshot.grades.append(contentsOf: items)
            }
            if let data = try? await callWS(
                token: token,
                function: "core_user_get_course_user_profiles",
                params: [("userlist[0][userid]", String(userID)), ("userlist[0][courseid]", String(course.id))]
            ), let roles = try? CampusExtrasParser.parseRoleShortNames(data) {
                let isTeaching = TARoleDetector.isTeaching(roleShortNames: roles)
                snapshot.teachingByCourseKey[course.identityKey] = isTeaching
                if !CourseIdentity.normalizedName(CourseIdentity.baseName(course.fullName)).isEmpty {
                    snapshot.teachingByCourseKey[CourseIdentity.nameKey(course.fullName)] = isTeaching
                }
            }
        }
        if !gradesOK && !courses.isEmpty { unavailable.append("grades") }

        let courseParams = courses.enumerated().map { ("courseids[\($0.offset)]", String($0.element.id)) }
        let byID = Dictionary(courses.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if !courseParams.isEmpty,
           let data = try? await callWS(token: token, function: "mod_forum_get_forums_by_courses", params: courseParams),
           let forums = try? CampusExtrasParser.parseForums(data) {
            for forum in forums.prefix(24) {
                guard let course = byID[forum.courseID],
                      let d = try? await callWS(
                        token: token,
                        function: "mod_forum_get_forum_discussions",
                        params: [("forumid", String(forum.id)), ("sortorder", "3"), ("page", "0"), ("perpage", "15")]
                      ),
                      let posts = try? CampusExtrasParser.parseDiscussions(d, forum: forum, course: course, source: source, userID: userID, now: now)
                else { continue }
                snapshot.forumPosts.append(contentsOf: posts)
            }
        } else if !courseParams.isEmpty {
            unavailable.append("forums")
        }

        snapshot.forumPosts.sort { $0.postedAt > $1.postedAt }
        snapshot.unavailableSections = unavailable
        return snapshot
    }
}

// MARK: - AJAX capture script (runs inside the same ephemeral SSO WebView as the dashboard)

public enum MoodleCampusExtrasScript {
    /// JS body (no IIFE wrapper) that, given `sesskey`, collects the extras bundle via
    /// `/lib/ajax/service.php` one function per request (a refused function never blocks the rest),
    /// then calls `done(jsonText)`. Hard-capped at 25 s and 12 courses.
    public static func makeCollectorJS() -> String {
        """
        function lumiCollectCampusExtras(sesskey, done) {
          var finished = false;
          var finish = function(bundle) {
            if (finished) return;
            finished = true;
            var wrapper = {};
            wrapper['\(CampusExtrasParser.ajaxBundleRootKey)'] = bundle;
            try { done(JSON.stringify(wrapper)); } catch (_) { done('{}'); }
          };
          var bundle = { userid: null, enrolled: null, notifications: null, updates: {}, grades: {}, forums: null, discussions: {}, roles: {} };
          setTimeout(function() { finish(bundle); }, 25000);
          var call = function(method, args) {
            var url = '/lib/ajax/service.php?sesskey=' + encodeURIComponent(sesskey) + '&info=' + method;
            return fetch(url, {
              method: 'POST', credentials: 'same-origin',
              headers: { 'Content-Type': 'application/json', 'Accept': 'application/json' },
              body: JSON.stringify([{ index: 0, methodname: method, args: args }])
            }).then(function(r) { return r.json(); }).then(function(res) {
              var first = Array.isArray(res) ? res[0] : null;
              if (!first || first.error) return null;
              return first.data;
            }).catch(function() { return null; });
          };
          var resolveUserId = function() {
            try {
              var el = document.querySelector('[data-userid]');
              if (el) { var v = parseInt(el.getAttribute('data-userid'), 10); if (v > 0) return v; }
            } catch (_) {}
            try {
              var html = document.documentElement ? document.documentElement.innerHTML : '';
              var m = html.match(/"userid"\\s*:\\s*(\\d+)/) || html.match(/user\\/profile\\.php\\?id=(\\d+)/);
              if (m) return parseInt(m[1], 10);
            } catch (_) {}
            return 0;
          };
          var uid = resolveUserId();
          bundle.userid = uid || null;
          var since = Math.floor(Date.now() / 1000) - 7 * 86400;
          call('core_course_get_enrolled_courses_by_timeline_classification', { offset: 0, limit: 50, classification: 'inprogress', sort: 'fullname' })
            .then(function(courses) {
              bundle.enrolled = courses;
              var list = (courses && courses.courses) ? courses.courses.slice(0, 12) : [];
              var ids = list.map(function(c) { return c.id; });
              var jobs = [];
              jobs.push(call('message_popup_get_popup_notifications', { useridto: uid, newestfirst: 1, limit: 25, offset: 0 })
                .then(function(d) { bundle.notifications = d; }));
              list.forEach(function(c) {
                jobs.push(call('core_course_get_updates_since', { courseid: c.id, since: since }).then(function(d) { if (d) bundle.updates[c.id] = d; }));
                jobs.push(call('gradereport_user_get_grade_items', { courseid: c.id, userid: uid }).then(function(d) { if (d) bundle.grades[c.id] = d; }));
                if (uid) {
                  jobs.push(call('core_user_get_course_user_profiles', { userlist: [{ userid: uid, courseid: c.id }] }).then(function(d) { if (d) bundle.roles[c.id] = d; }));
                }
              });
              if (ids.length) {
                jobs.push(call('mod_forum_get_forums_by_courses', { courseids: ids }).then(function(forums) {
                  bundle.forums = forums;
                  var sub = (Array.isArray(forums) ? forums : []).slice(0, 24).map(function(f) {
                    return call('mod_forum_get_forum_discussions', { forumid: f.id, sortorder: 3, page: 0, perpage: 15 })
                      .then(function(d) { if (d) bundle.discussions[f.id] = d; });
                  });
                  return Promise.all(sub);
                }));
              }
              return Promise.all(jobs);
            })
            .then(function() { finish(bundle); })
            .catch(function() { finish(bundle); });
        }
        """
    }
}

// MARK: - Offline cache

public final class CampusExtrasOfflineCache: Sendable {
    private let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directoryURL = appSupport.appendingPathComponent("LumiLite", isDirectory: true)
        }
    }

    public func fileURL(for source: CampusExtrasSource) -> URL {
        directoryURL.appendingPathComponent("campus-extras-\(source.rawValue).json")
    }

    public func save(_ snapshot: CampusExtrasSnapshot) {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            try encoder.encode(snapshot).write(to: fileURL(for: snapshot.source), options: [.atomic])
        } catch {}
    }

    public func load(for source: CampusExtrasSource) -> CampusExtrasSnapshot? {
        guard let data = try? Data(contentsOf: fileURL(for: source)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(CampusExtrasSnapshot.self, from: data)
    }

    public func clear(for source: CampusExtrasSource) {
        try? FileManager.default.removeItem(at: fileURL(for: source))
    }
}

extension URL {
    /// Appends one query item (used for Moodle deep links).
    func lumiQuery(name: String, value: String) -> URL {
        guard var comps = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: name, value: value))
        comps.queryItems = items
        return comps.url ?? self
    }
}
