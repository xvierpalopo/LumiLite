import Foundation
import Observation

// MARK: - Course Identity

/// Stable key for a course across SCELE/EMAS/eLOK/Edunex deadlines, SLCM/SIMASTER/SIX sessions,
/// SIBANGKU seats and Moodle grades. Code wins when present; otherwise the normalized name
/// without its parallel-class suffix (`Basis Data (A)` -> `basis data`).
public enum CourseIdentity {
    public static func key(code: String, name: String) -> String {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCode.isEmpty {
            return "code:" + trimmedCode.lowercased()
        }
        return "name:" + normalizedName(baseName(name))
    }

    public static func normalizedName(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Strips a trailing parallel-class marker such as `(A)`, `(Kelas B)` or `- C`.
    public static func baseName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let section = parallelSection(trimmed), let range = trimmed.range(of: "(\(section))", options: [.backwards]) {
            return String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    /// Returns the parallel-class label encoded as `Course (X)` by the schedule providers.
    public static func parallelSection(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(")"), let open = trimmed.lastIndex(of: "(") else { return nil }
        let inner = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !inner.isEmpty, inner.count <= 24 else { return nil }
        return inner
    }

    /// Name-only key, used to match an SLCM session (no code) against LMS deadlines with a code.
    public static func nameKey(_ name: String) -> String {
        "name:" + normalizedName(baseName(name))
    }
}

// MARK: - Persisted Customization State

/// Local, per-campus course customization (rename, TA, hidden courses, removed Due items,
/// manual classes, "Not my class", parallel-class picks, RPS topics, inbox read marks).
public struct CampusCourseCustomizationState: Codable, Equatable, Sendable {
    public var aliases: [String: String] = [:]
    /// Manual TA marks: `true` forces TA, `false` forces "not TA" even if Moodle roles say otherwise.
    public var taOverrides: [String: Bool] = [:]
    /// TA roles auto-detected from Moodle enrolment metadata.
    public var detectedTA: [String: Bool] = [:]
    public var hiddenCourses: Set<String> = []
    public var dismissedDeadlineIDs: Set<String> = []
    public var hiddenSessionIDs: Set<String> = []
    public var manualClasses: [ClassSession] = []
    public var parallelChoice: [String: String] = [:]
    public var todoLinkedDeadlineIDs: Set<String> = []
    public var inboxReadIDs: Set<String> = []
    public var seenGradeIDs: Set<String> = []
    public var gradesHidden: Bool = false
    public var rpsPlans: [String: CourseRPSPlan] = [:]
    public var termStart: Date? = nil

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aliases = try c.decodeIfPresent([String: String].self, forKey: .aliases) ?? [:]
        taOverrides = try c.decodeIfPresent([String: Bool].self, forKey: .taOverrides) ?? [:]
        detectedTA = try c.decodeIfPresent([String: Bool].self, forKey: .detectedTA) ?? [:]
        hiddenCourses = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenCourses) ?? []
        dismissedDeadlineIDs = try c.decodeIfPresent(Set<String>.self, forKey: .dismissedDeadlineIDs) ?? []
        hiddenSessionIDs = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenSessionIDs) ?? []
        manualClasses = try c.decodeIfPresent([ClassSession].self, forKey: .manualClasses) ?? []
        parallelChoice = try c.decodeIfPresent([String: String].self, forKey: .parallelChoice) ?? [:]
        todoLinkedDeadlineIDs = try c.decodeIfPresent(Set<String>.self, forKey: .todoLinkedDeadlineIDs) ?? []
        inboxReadIDs = try c.decodeIfPresent(Set<String>.self, forKey: .inboxReadIDs) ?? []
        seenGradeIDs = try c.decodeIfPresent(Set<String>.self, forKey: .seenGradeIDs) ?? []
        gradesHidden = try c.decodeIfPresent(Bool.self, forKey: .gradesHidden) ?? false
        rpsPlans = try c.decodeIfPresent([String: CourseRPSPlan].self, forKey: .rpsPlans) ?? [:]
        termStart = try c.decodeIfPresent(Date.self, forKey: .termStart)
    }

    private enum CodingKeys: String, CodingKey {
        case aliases, taOverrides, detectedTA, hiddenCourses, dismissedDeadlineIDs, hiddenSessionIDs
        case manualClasses, parallelChoice, todoLinkedDeadlineIDs, inboxReadIDs, seenGradeIDs
        case gradesHidden, rpsPlans, termStart
    }

    // MARK: Pure queries

    public func alias(forKey key: String) -> String? {
        guard let value = aliases[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    /// Looks up an alias by code key first, then by name key (so a rename made on an SLCM
    /// session without a code still applies to the SCELE course with a code, and vice versa).
    public func alias(code: String, name: String) -> String? {
        if let hit = alias(forKey: CourseIdentity.key(code: code, name: name)) { return hit }
        return alias(forKey: CourseIdentity.nameKey(name))
    }

    public func displayName(code: String, name: String) -> String {
        alias(code: code, name: name) ?? name
    }

    public func isTA(code: String, name: String) -> Bool {
        for key in [CourseIdentity.key(code: code, name: name), CourseIdentity.nameKey(name)] {
            if let manual = taOverrides[key] { return manual }
        }
        for key in [CourseIdentity.key(code: code, name: name), CourseIdentity.nameKey(name)] {
            if detectedTA[key] == true { return true }
        }
        return false
    }

    public func isTAAutoDetected(code: String, name: String) -> Bool {
        detectedTA[CourseIdentity.key(code: code, name: name)] == true
            || detectedTA[CourseIdentity.nameKey(name)] == true
    }

    public func isHidden(code: String, name: String) -> Bool {
        hiddenCourses.contains(CourseIdentity.key(code: code, name: name))
            || hiddenCourses.contains(CourseIdentity.nameKey(name))
    }

    /// Deadlines that belong on the student's Due list and drive `DeadlineAlertState`:
    /// TA courses, hidden courses ("Leave it out of your schedule and Due") and items removed
    /// from Due never reach the mascot.
    public func studentDeadlines(_ deadlines: [AcademicDeadline]) -> [AcademicDeadline] {
        deadlines.filter { item in
            !dismissedDeadlineIDs.contains(item.id)
                && !isTA(code: item.courseCode, name: item.courseName)
                && !isHidden(code: item.courseCode, name: item.courseName)
        }
    }

    /// Deadlines filtered out only because the course is marked TA (shown as a quiet TA section).
    public func teachingDeadlines(_ deadlines: [AcademicDeadline]) -> [AcademicDeadline] {
        deadlines.filter { isTA(code: $0.courseCode, name: $0.courseName) && !dismissedDeadlineIDs.contains($0.id) }
    }

    /// Applies "Not my class", parallel-class picks, hidden courses and manual classes to the
    /// synced weekly schedule.
    public func effectiveSessions(_ synced: [ClassSession]) -> [ClassSession] {
        let filtered = synced.filter { session in
            if hiddenSessionIDs.contains(session.id) { return false }
            if isHidden(code: session.courseCode, name: session.courseName) { return false }
            if let section = CourseIdentity.parallelSection(session.courseName) {
                let baseKey = CourseIdentity.nameKey(session.courseName)
                if let chosen = parallelChoice[baseKey], chosen != section { return false }
            }
            return true
        }
        let manual = manualClasses.filter { !hiddenSessionIDs.contains($0.id) }
        return (filtered + manual).sorted { lhs, rhs in
            if lhs.weekday != rhs.weekday { return lhs.weekday < rhs.weekday }
            if lhs.startHour != rhs.startHour { return lhs.startHour < rhs.startHour }
            if lhs.startMinute != rhs.startMinute { return lhs.startMinute < rhs.startMinute }
            return lhs.courseName < rhs.courseName
        }
    }

    /// Display copies for Today, Calendar, To-Do and reminders: renamed courses carry the
    /// user's name (code cleared so labels that prefer the code still show the alias).
    /// Never feed these back into customization lookups; keys use the original names.
    public func aliased(_ deadlines: [AcademicDeadline]) -> [AcademicDeadline] {
        deadlines.map { item in
            guard let alias = alias(code: item.courseCode, name: item.courseName) else { return item }
            return AcademicDeadline(id: item.id, campus: item.campus, courseCode: "", courseName: alias,
                                    title: item.title, dueDate: item.dueDate,
                                    submissionStatus: item.submissionStatus, sourceURL: item.sourceURL)
        }
    }

    public func aliased(_ sessions: [ClassSession]) -> [ClassSession] {
        sessions.map { session in
            guard let alias = alias(code: session.courseCode, name: CourseIdentity.baseName(session.courseName)) else { return session }
            return ClassSession(id: session.id, campus: session.campus, courseCode: session.courseCode, courseName: alias,
                                weekday: session.weekday, startHour: session.startHour, startMinute: session.startMinute,
                                endHour: session.endHour, endMinute: session.endMinute,
                                location: session.location, lecturer: session.lecturer)
        }
    }

    /// Courses offered in more than one parallel class with no pick yet:
    /// "Which class of {course} are you in?"
    public func pendingParallelChoices(_ synced: [ClassSession]) -> [ParallelClassQuestion] {
        var sectionsByBase: [String: (name: String, sections: Set<String>)] = [:]
        for session in synced where !hiddenSessionIDs.contains(session.id) {
            guard let section = CourseIdentity.parallelSection(session.courseName) else { continue }
            let baseKey = CourseIdentity.nameKey(session.courseName)
            var entry = sectionsByBase[baseKey] ?? (CourseIdentity.baseName(session.courseName), [])
            entry.sections.insert(section)
            sectionsByBase[baseKey] = entry
        }
        return sectionsByBase
            .filter { $0.value.sections.count > 1 && parallelChoice[$0.key] == nil }
            .map { ParallelClassQuestion(courseKey: $0.key, courseName: $0.value.name, sections: $0.value.sections.sorted()) }
            .sorted { $0.courseName < $1.courseName }
    }
}

public struct ParallelClassQuestion: Identifiable, Equatable, Sendable {
    public let courseKey: String
    public let courseName: String
    public let sections: [String]
    public var id: String { courseKey }

    public init(courseKey: String, courseName: String, sections: [String]) {
        self.courseKey = courseKey
        self.courseName = courseName
        self.sections = sections
    }
}

// MARK: - Store

/// Persistent store for `CampusCourseCustomizationState`, one JSON file per campus in
/// `~/Library/Application Support/LumiLite/` (no secrets are kept here).
@MainActor
@Observable
public final class CampusCourseCustomizationStore {
    public private(set) var campus: CampusProfile
    public private(set) var state: CampusCourseCustomizationState

    private let directoryURL: URL

    public init(campus: CampusProfile, directoryURL: URL? = nil) {
        self.campus = campus
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directoryURL = appSupport.appendingPathComponent("LumiLite", isDirectory: true)
        }
        self.state = Self.load(campus: campus, directoryURL: self.directoryURL) ?? CampusCourseCustomizationState()
    }

    public func fileURL(for campus: CampusProfile) -> URL {
        directoryURL.appendingPathComponent("campus-courses-\(campus.rawValue).json")
    }

    /// Re-binds the store to another campus profile (each campus keeps its own customizations).
    public func switchCampus(_ newCampus: CampusProfile) {
        guard newCampus != campus else { return }
        campus = newCampus
        state = Self.load(campus: newCampus, directoryURL: directoryURL) ?? CampusCourseCustomizationState()
    }

    // MARK: Rename

    public func displayName(code: String, name: String) -> String {
        state.displayName(code: code, name: name)
    }

    public func rename(code: String, name: String, to newName: String) {
        let key = CourseIdentity.key(code: code, name: name)
        let nameKey = CourseIdentity.nameKey(name)
        let cleaned = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Empty goes back to {name}" and a rename equal to the original is a reset.
        if cleaned.isEmpty || cleaned == name.trimmingCharacters(in: .whitespacesAndNewlines) {
            resetName(code: code, name: name)
            return
        }
        let capped = String(cleaned.prefix(80))
        state.aliases[key] = capped
        if !CourseIdentity.normalizedName(CourseIdentity.baseName(name)).isEmpty {
            state.aliases[nameKey] = capped
        }
        persist()
    }

    /// "Use SCELE's name": drops the alias under both code and name keys.
    public func resetName(code: String, name: String) {
        state.aliases.removeValue(forKey: CourseIdentity.key(code: code, name: name))
        state.aliases.removeValue(forKey: CourseIdentity.nameKey(name))
        persist()
    }

    // MARK: TA

    public func isTA(code: String, name: String) -> Bool {
        state.isTA(code: code, name: name)
    }

    public func setTA(code: String, name: String, isTA: Bool) {
        let key = CourseIdentity.key(code: code, name: name)
        let nameKey = CourseIdentity.nameKey(name)
        let hasName = !CourseIdentity.normalizedName(CourseIdentity.baseName(name)).isEmpty
        let autoDetected = state.isTAAutoDetected(code: code, name: name)
        if isTA == autoDetected {
            // Matches Moodle's roles: no manual override needed.
            state.taOverrides.removeValue(forKey: key)
            if hasName { state.taOverrides.removeValue(forKey: nameKey) }
        } else {
            state.taOverrides[key] = isTA
            if hasName { state.taOverrides[nameKey] = isTA }
        }
        persist()
    }

    /// Merges roles detected from Moodle enrolment metadata. Only keys present in `detected` are touched.
    public func applyDetectedTA(_ detected: [String: Bool]) {
        guard !detected.isEmpty else { return }
        var changed = false
        for (key, value) in detected where state.detectedTA[key] != value {
            state.detectedTA[key] = value
            changed = true
        }
        if changed { persist() }
    }

    // MARK: Hidden courses / Due dismissals

    public func setHidden(code: String, name: String, hidden: Bool) {
        let key = CourseIdentity.key(code: code, name: name)
        let nameKey = CourseIdentity.nameKey(name)
        let hasName = !CourseIdentity.normalizedName(CourseIdentity.baseName(name)).isEmpty
        if hidden {
            state.hiddenCourses.insert(key)
            if hasName { state.hiddenCourses.insert(nameKey) }
        } else {
            state.hiddenCourses.remove(key)
            state.hiddenCourses.remove(nameKey)
        }
        persist()
    }

    public func dismissDeadline(id: String) {
        state.dismissedDeadlineIDs.insert(id)
        persist()
    }

    public func restoreDeadline(id: String) {
        state.dismissedDeadlineIDs.remove(id)
        persist()
    }

    public func restoreAllDismissedDeadlines() {
        state.dismissedDeadlineIDs.removeAll()
        persist()
    }

    public func markTodoLinked(deadlineID: String) {
        state.todoLinkedDeadlineIDs.insert(deadlineID)
        persist()
    }

    // MARK: Schedule edits

    public func hideSession(id: String) {
        if let manualIndex = state.manualClasses.firstIndex(where: { $0.id == id }) {
            state.manualClasses.remove(at: manualIndex)
        } else {
            state.hiddenSessionIDs.insert(id)
        }
        persist()
    }

    public func unhideAllSessions() {
        state.hiddenSessionIDs.removeAll()
        persist()
    }

    @discardableResult
    public func addManualClass(
        courseName: String,
        courseCode: String = "",
        weekday: Int,
        startHour: Int,
        startMinute: Int,
        endHour: Int,
        endMinute: Int,
        room: String = ""
    ) -> ClassSession? {
        let name = courseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, (1...7).contains(weekday) else { return nil }
        guard endHour * 60 + endMinute > startHour * 60 + startMinute else { return nil }
        let session = ClassSession(
            id: "manual-\(UUID().uuidString)",
            campus: campus,
            courseCode: courseCode,
            courseName: name,
            weekday: weekday,
            startHour: startHour,
            startMinute: startMinute,
            endHour: endHour,
            endMinute: endMinute,
            location: room.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        state.manualClasses.append(session)
        persist()
        return session
    }

    public func chooseParallelClass(courseKey: String, section: String) {
        state.parallelChoice[courseKey] = section
        persist()
    }

    // MARK: Inbox & grades

    public func markInboxRead(_ ids: [String]) {
        let before = state.inboxReadIDs.count
        state.inboxReadIDs.formUnion(ids)
        if state.inboxReadIDs.count != before { persist() }
    }

    public func markGradesSeen(_ ids: [String]) {
        let before = state.seenGradeIDs.count
        state.seenGradeIDs.formUnion(ids)
        if state.seenGradeIDs.count != before { persist() }
    }

    public func setGradesHidden(_ hidden: Bool) {
        state.gradesHidden = hidden
        persist()
    }

    // MARK: RPS

    public func setRPSPlan(_ plan: CourseRPSPlan?, forCourseKey key: String) {
        state.rpsPlans[key] = plan
        persist()
    }

    public func setRPSPlan(_ plan: CourseRPSPlan?, code: String, name: String) {
        let key = CourseIdentity.key(code: code, name: name)
        let nameKey = CourseIdentity.nameKey(name)
        state.rpsPlans[key] = plan
        if !CourseIdentity.normalizedName(CourseIdentity.baseName(name)).isEmpty {
            state.rpsPlans[nameKey] = plan
        }
        persist()
    }

    public func setTermStart(_ date: Date?) {
        state.termStart = date
        persist()
    }

    /// "Start over: forget my picks and read the courses again".
    public func resetAll() {
        state = CampusCourseCustomizationState()
        persist()
    }

    // MARK: Persistence

    private func persist() {
        let url = fileURL(for: campus)
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            let data = try encoder.encode(state)
            try data.write(to: url, options: [.atomic])
        } catch {
            // Non-fatal: customization is best-effort local state.
        }
    }

    private static func load(campus: CampusProfile, directoryURL: URL) -> CampusCourseCustomizationState? {
        let url = directoryURL.appendingPathComponent("campus-courses-\(campus.rawValue).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(CampusCourseCustomizationState.self, from: data)
    }
}
