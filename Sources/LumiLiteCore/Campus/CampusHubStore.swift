import Foundation
import Observation

public enum SibangkuSyncState: Equatable, Sendable {
    case idle
    case loading
    case needsSignIn
    case failed(String)
}

/// "Recent grades" / Inbox "New grade in {course}".
public struct CampusNewGradeNotice: Identifiable, Equatable, Sendable {
    public let grade: CampusGradeItem
    public var id: String { grade.id }
}

/// Per-course grade group for the Grades page.
public struct CampusCourseGrades: Identifiable, Equatable, Sendable {
    public let course: CampusCourseRef
    public let source: CampusExtrasSource
    public let total: CampusGradeItem?
    public let items: [CampusGradeItem]
    public var id: String { "\(source.rawValue):\(course.id)" }
}

/// Owns everything the Campus tab shows beyond deadlines and the weekly schedule:
/// SIBANGKU seats, Inbox, grades, forum posts, and the local course customizations
/// (rename, TA, hidden, Not my class, manual classes, RPS topics). No timers: data refreshes on
/// the 1-door SSO sync, on manual refresh, or when the page opens with a stale cache.
@MainActor
@Observable
public final class CampusHubStore {
    public let customization: CampusCourseCustomizationStore
    public private(set) var campus: CampusProfile
    public private(set) var extras: [CampusExtrasSource: CampusExtrasSnapshot] = [:]
    public private(set) var sibangku: SibangkuSnapshot?
    public private(set) var sibangkuState: SibangkuSyncState = .idle
    public private(set) var isRefreshingExtras: Bool = false
    public private(set) var extrasError: String?
    /// Active Campus sub-page (kept here so it survives page switches).
    public var selectedPage: CampusSubPage = .due

    /// Minimum age before opening the page triggers a token-mode refresh (30 minutes).
    public static let extrasStaleAge: TimeInterval = 30 * 60

    private let extrasCache: CampusExtrasOfflineCache
    private let sibangkuCache: SibangkuOfflineCache

    public init(
        campus: CampusProfile,
        customizationDirectory: URL? = nil,
        extrasCache: CampusExtrasOfflineCache = CampusExtrasOfflineCache(),
        sibangkuCache: SibangkuOfflineCache = SibangkuOfflineCache()
    ) {
        self.campus = campus
        self.customization = CampusCourseCustomizationStore(campus: campus, directoryURL: customizationDirectory)
        self.extrasCache = extrasCache
        self.sibangkuCache = sibangkuCache
        restoreCaches()
    }

    // MARK: Campus switching

    nonisolated public static func sources(for campus: CampusProfile) -> [CampusExtrasSource] {
        switch campus {
        case .ui: return [.scele, .emas3]
        case .ugm: return [.elok]
        case .itb: return []
        }
    }

    /// Whether Inbox / Grades / Forum have any Moodle LMS to read from on this campus.
    public var supportsLMSExtras: Bool { !Self.sources(for: campus).isEmpty }

    public func switchCampus(_ newCampus: CampusProfile) {
        guard newCampus != campus else { return }
        campus = newCampus
        customization.switchCampus(newCampus)
        extras = [:]
        restoreCaches()
    }

    /// Wipes cached extras and seats (used on disconnect / campus switch with credential wipe).
    public func clearSyncedData() {
        for source in CampusExtrasSource.allCases { extrasCache.clear(for: source) }
        sibangkuCache.clear()
        extras = [:]
        sibangku = nil
        sibangkuState = .idle
        extrasError = nil
    }

    private func restoreCaches() {
        for source in Self.sources(for: campus) {
            if let cached = extrasCache.load(for: source) {
                extras[source] = cached
            }
        }
        sibangku = campus == .ui ? sibangkuCache.load() : nil
    }

    // MARK: Ingest

    public func ingest(_ snapshot: CampusExtrasSnapshot) {
        guard Self.sources(for: campus).contains(snapshot.source) else { return }
        var merged = snapshot
        // "New on course pages" is a delta: keep earlier fresh entries the user has not opened yet.
        if let previous = extras[snapshot.source] {
            let newIDs = Set(snapshot.fresh.map(\.id))
            let carried = previous.fresh.filter { !newIDs.contains($0.id) && !customization.state.inboxReadIDs.contains($0.id) }
            merged.fresh = (snapshot.fresh + carried).sorted { $0.detectedAt > $1.detectedAt }
        }
        extras[snapshot.source] = merged
        extrasCache.save(merged)
        customization.applyDetectedTA(snapshot.teachingByCourseKey)
        extrasError = nil
    }

    /// Parses an AJAX bundle captured by the dashboard script during an ephemeral SSO sync.
    public func ingestExtrasPayload(source: CampusExtrasSource, raw: String, now: Date = Date()) {
        guard let data = raw.data(using: .utf8) else { return }
        do {
            ingest(try CampusExtrasParser.parseAJAXBundle(data, source: source, now: now))
        } catch {
            extrasError = error.localizedDescription
        }
    }

    public func ingest(report: UnifiedCampusSyncReport) {
        for (source, raw) in report.campusExtrasPayloads {
            ingestExtrasPayload(source: source, raw: raw, now: report.syncedAt)
        }
        if let seats = report.sibangkuSnapshot {
            ingestSibangku(seats)
        } else if report.stepErrors[.sibangkuExams] != nil {
            sibangkuState = .needsSignIn
        }
    }

    public func ingestSibangku(_ snapshot: SibangkuSnapshot) {
        guard campus == .ui else { return }
        sibangku = snapshot
        sibangkuCache.save(snapshot)
        sibangkuState = .idle
    }

    // MARK: Refresh

    public func isExtrasStale(now: Date = Date()) -> Bool {
        let sources = Self.sources(for: campus)
        guard !sources.isEmpty else { return false }
        let oldest = sources.compactMap { extras[$0]?.syncedAt }.min()
        guard let oldest else { return true }
        return now.timeIntervalSince(oldest) >= Self.extrasStaleAge
    }

    /// Token-mode refresh (Moodle REST). SSO-WebView accounts refresh through the 1-door sync instead.
    public func refreshExtrasViaTokens(
        moodle: MoodleLMSProvider?,
        emas3: Emas3UIProvider?,
        now: Date = Date()
    ) async {
        guard !isRefreshingExtras else { return }
        isRefreshingExtras = true
        defer { isRefreshingExtras = false }
        var gotAny = false
        if let moodle, Self.sources(for: campus).contains(moodle.campusExtrasSource) {
            let since = extras[moodle.campusExtrasSource]?.syncedAt
            if let snapshot = await moodle.fetchCampusExtrasWithToken(since: since, now: now) {
                ingest(snapshot)
                gotAny = true
            }
        }
        if let emas3, campus == .ui {
            if let snapshot = await emas3.fetchCampusExtrasWithToken(since: extras[.emas3]?.syncedAt, now: now) {
                ingest(snapshot)
                gotAny = true
            }
        }
        if !gotAny && extras.isEmpty {
            extrasError = nil
        }
    }

    /// Standalone SIBANGKU read ("Read again"): one ephemeral WebView, destroyed right after.
    public func refreshSibangku(engine: (any EphemeralWebSyncRunning)? = nil, now: Date = Date()) async {
        guard campus == .ui, sibangkuState != .loading else { return }
        sibangkuState = .loading
        let runner = engine ?? EphemeralWebSyncEngine()
        defer { runner.cancel() }
        do {
            let result = try await runner.run(request: SibangkuSync.makeStandaloneRequest())
            guard let raw = SibangkuSync.payload(from: result.interceptedPayloads), let data = raw.data(using: .utf8) else {
                sibangkuState = .needsSignIn
                return
            }
            ingestSibangku(try SibangkuParser.parse(json: data, checkedAt: now))
        } catch {
            sibangkuState = .failed(error.localizedDescription)
        }
    }

    // MARK: Derived: names, deadlines, schedule

    public func displayName(code: String, name: String) -> String {
        customization.displayName(code: code, name: name)
    }

    public func displayName(for course: CampusCourseRef) -> String {
        customization.displayName(code: course.shortName, name: course.fullName)
    }

    public func studentDeadlines(_ raw: [AcademicDeadline]) -> [AcademicDeadline] {
        customization.state.studentDeadlines(raw)
    }

    public func effectiveSessions(_ raw: [ClassSession]) -> [ClassSession] {
        customization.state.effectiveSessions(raw)
    }

    /// Courses known from any source (LMS extras, deadlines, schedule), deduplicated by identity key.
    public func knownCourses(deadlines: [AcademicDeadline], sessions: [ClassSession]) -> [CampusCourseSummary] {
        var byKey: [String: CampusCourseSummary] = [:]
        func add(code: String, name: String, origin: CampusCourseSummary.Origin) {
            guard !name.trimmingCharacters(in: .whitespaces).isEmpty || !code.isEmpty else { return }
            let key = CourseIdentity.key(code: code, name: name)
            let nameKey = CourseIdentity.nameKey(name)
            if let existingKey = byKey.keys.first(where: { $0 == key || byKey[$0]?.nameKey == nameKey }) {
                byKey[existingKey]?.origins.insert(origin)
                return
            }
            byKey[key] = CampusCourseSummary(code: code, name: CourseIdentity.baseName(name), nameKey: nameKey, origins: [origin])
        }
        for snapshot in extras.values {
            for course in snapshot.courses { add(code: course.shortName, name: course.fullName, origin: .lms) }
        }
        for item in deadlines { add(code: item.courseCode, name: item.courseName, origin: .deadlines) }
        for session in sessions { add(code: session.courseCode, name: session.courseName, origin: session.id.hasPrefix("manual-") ? .manual : .schedule) }
        return byKey.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Derived: Inbox

    public var notifications: [CampusNotification] {
        Self.sources(for: campus).flatMap { extras[$0]?.notifications ?? [] }.sorted { $0.createdAt > $1.createdAt }
    }

    public var freshMaterials: [CampusFreshMaterial] {
        Self.sources(for: campus).flatMap { extras[$0]?.fresh ?? [] }
            .filter { !customization.state.inboxReadIDs.contains($0.id) }
            .sorted { $0.detectedAt > $1.detectedAt }
    }

    public func isUnread(_ notification: CampusNotification) -> Bool {
        !notification.isReadOnServer && !customization.state.inboxReadIDs.contains(notification.id)
    }

    public func newGradeNotices(now: Date = Date()) -> [CampusNewGradeNotice] {
        let cutoff = now.addingTimeInterval(-14 * 86_400)
        return grades
            .filter { !$0.isCourseTotal && ($0.gradedAt ?? .distantPast) >= cutoff && !customization.state.seenGradeIDs.contains($0.id) }
            .sorted { ($0.gradedAt ?? .distantPast) > ($1.gradedAt ?? .distantPast) }
            .map { CampusNewGradeNotice(grade: $0) }
    }

    public func inboxUnreadCount(now: Date = Date()) -> Int {
        notifications.filter(isUnread).count + freshMaterials.count + newGradeNotices(now: now).count
    }

    public func markAllInboxRead(now: Date = Date()) {
        customization.markInboxRead(notifications.map(\.id) + freshMaterials.map(\.id))
        customization.markGradesSeen(newGradeNotices(now: now).map(\.id))
    }

    // MARK: Derived: grades & forum

    public var grades: [CampusGradeItem] {
        Self.sources(for: campus).flatMap { extras[$0]?.grades ?? [] }
    }

    public func recentGrades(limit: Int = 6) -> [CampusGradeItem] {
        Array(grades.filter { !$0.isCourseTotal }
            .sorted { ($0.gradedAt ?? .distantPast) > ($1.gradedAt ?? .distantPast) }
            .prefix(limit))
    }

    public var gradesByCourse: [CampusCourseGrades] {
        let grouped = Dictionary(grouping: grades) { "\($0.source.rawValue):\($0.course.id)" }
        return grouped.values.compactMap { items -> CampusCourseGrades? in
            guard let first = items.first else { return nil }
            return CampusCourseGrades(
                course: first.course,
                source: first.source,
                total: items.first(where: \.isCourseTotal),
                items: items.filter { !$0.isCourseTotal }.sorted { ($0.gradedAt ?? .distantPast) > ($1.gradedAt ?? .distantPast) }
            )
        }
        .sorted { displayName(for: $0.course).localizedCaseInsensitiveCompare(displayName(for: $1.course)) == .orderedAscending }
    }

    public var forumPosts: [CampusForumPost] {
        Self.sources(for: campus).flatMap { extras[$0]?.forumPosts ?? [] }
            .filter { !customization.state.dismissedDeadlineIDs.contains($0.id) }
            .filter { !customization.state.isHidden(code: $0.course.shortName, name: $0.course.fullName) }
            .sorted { $0.postedAt > $1.postedAt }
    }

    public var lastExtrasSyncedAt: Date? {
        Self.sources(for: campus).compactMap { extras[$0]?.syncedAt }.max()
    }

    public var unavailableExtrasSections: Set<String> {
        let sources = Self.sources(for: campus).filter { extras[$0] != nil }
        guard !sources.isEmpty else { return [] }
        // Unavailable only when every connected source refused it.
        return sources.map { Set(extras[$0]?.unavailableSections ?? []) }.reduce(Set(CampusExtrasSourceSections.all)) { $0.intersection($1) }
    }

    // MARK: Derived: exams

    public func examPeriod(now: Date = Date()) -> ExamPeriod? {
        guard let seats = sibangku?.seats else { return nil }
        return SibangkuParser.period(seats: seats, now: now, termStart: customization.state.termStart)
    }

    /// Topics an exam covers, from the course plan (midterm weeks 1–7, finals 8–16).
    public func examTopics(for seat: SibangkuExamSeat, kind: ExamPeriodKind?) -> [String] {
        let examKey = CourseIdentity.nameKey(seat.course)
        let examNorm = CourseIdentity.normalizedName(seat.course)
        let plan = customization.state.rpsPlans.first { key, _ in
            if key == examKey { return true }
            let keyNorm = key.replacingOccurrences(of: "name:", with: "").replacingOccurrences(of: "code:", with: "")
            return !keyNorm.isEmpty && (keyNorm.contains(examNorm) || examNorm.contains(keyNorm))
        }?.value
        guard let plan else { return [] }
        let weeks: ClosedRange<Int> = (kind ?? .midterm) == .midterm ? 1...7 : 8...16
        return plan.topicsByWeek
            .filter { weeks.contains($0.key) && !RPSTopicParser.isExamWeek($0.value) }
            .sorted { $0.key < $1.key }
            .map(\.value)
    }

    public func rpsPlanKey(code: String, name: String) -> String {
        CourseIdentity.key(code: code, name: name)
    }

    public func rpsPlan(code: String, name: String) -> CourseRPSPlan? {
        customization.state.rpsPlans[CourseIdentity.key(code: code, name: name)]
            ?? customization.state.rpsPlans[CourseIdentity.nameKey(name)]
    }

    public func topicThisWeek(code: String, name: String, now: Date = Date()) -> String? {
        guard let plan = rpsPlan(code: code, name: name) else { return nil }
        let start = customization.state.termStart ?? CampusTermCalendar.defaultTermStart(now: now)
        guard let week = CampusTermCalendar.currentWeek(termStart: start, now: now) else { return nil }
        return plan.topic(forWeek: week)
    }
}

public enum CampusExtrasSourceSections {
    public static let all = ["notifications", "updates", "grades", "forums"]
}

public struct CampusCourseSummary: Identifiable, Equatable, Sendable {
    public enum Origin: String, Hashable, Sendable {
        case lms
        case deadlines
        case schedule
        case manual
    }

    public let code: String
    public let name: String
    public let nameKey: String
    public var origins: Set<Origin>

    public var id: String { CourseIdentity.key(code: code, name: name) }
}
