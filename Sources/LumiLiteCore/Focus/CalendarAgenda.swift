import Foundation
import Observation

// MARK: - Event kinds, legend styles

public enum CalendarEventKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case classSession
    case slot
    case lmsDue
    case deadline
    case todo
    case studyPlan
    case exam

    public var id: String { rawValue }

    public func title(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .classSession: return isID ? "Kelas" : "Classes"
        case .slot: return isID ? "Jadwal mingguan" : "Every week"
        case .lmsDue: return isID ? "Tugas kampus" : "Due"
        case .deadline: return isID ? "Tenggat" : "Deadlines"
        case .todo: return "To-do"
        case .studyPlan: return isID ? "Rencana belajar" : "Study plan"
        case .exam: return isID ? "Ujian" : "Exams"
        }
    }

    public var defaultColorHex: String {
        switch self {
        case .classSession: return "#60a5fa"
        case .slot: return "#2dd4bf"
        case .lmsDue: return "#fb923c"
        case .deadline: return "#f87171"
        case .todo: return "#4ade80"
        case .studyPlan: return "#c084fc"
        case .exam: return "#facc15"
        }
    }

    public var defaultShape: CalendarMarkShape {
        switch self {
        case .classSession, .slot: return .bar
        case .lmsDue, .deadline: return .dot
        case .todo: return .ring
        case .studyPlan: return .square
        case .exam: return .diamond
        }
    }
}

public enum CalendarMarkShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case dot, ring, square, diamond, bar
    public var id: String { rawValue }
}

public struct CalendarKindStyle: Codable, Equatable, Sendable {
    public var colorHex: String
    public var shape: CalendarMarkShape

    public init(colorHex: String, shape: CalendarMarkShape) {
        self.colorHex = colorHex
        self.shape = shape
    }
}

public enum CalendarViewMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case month, week, day
    public var id: String { rawValue }

    public func title(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .month: return isID ? "Bulan" : "Month"
        case .week: return isID ? "Minggu" : "Week"
        case .day: return isID ? "Hari" : "Day"
        }
    }
}

/// A user slot repeating every week ("Every {day}: what's on?").
public struct RecurringSlot: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var weekday: Int // 1 = Sunday … 7 = Saturday
    public var startMinutes: Int
    public var endMinutes: Int

    public init(id: UUID = UUID(), title: String, weekday: Int, startMinutes: Int, endMinutes: Int) {
        self.id = id
        self.title = title
        self.weekday = min(max(weekday, 1), 7)
        self.startMinutes = min(max(startMinutes, 0), 24 * 60 - 1)
        self.endMinutes = min(max(endMinutes, self.startMinutes + 5), 24 * 60)
    }
}

/// One study block of a plan (proposed or accepted).
public struct StudyBlock: Identifiable, Codable, Equatable, Sendable {
    public var id: String { key }
    public let itemID: String
    public let title: String
    public let start: Date
    public let end: Date

    public init(itemID: String, title: String, start: Date, end: Date) {
        self.itemID = itemID
        self.title = title
        self.start = start
        self.end = end
    }

    public var key: String { "\(itemID)@\(Int(start.timeIntervalSince1970))" }
    public var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

// MARK: - Preferences store

@MainActor
@Observable
public final class CalendarPreferencesStore {
    public nonisolated static let storageKey = "di.calendar"

    public private(set) var slots: [RecurringSlot] = []
    public private(set) var styleOverrides: [String: CalendarKindStyle] = [:]
    public private(set) var hiddenKinds: Set<CalendarEventKind> = []
    public private(set) var acceptedBlocks: [StudyBlock] = []
    public private(set) var skippedBlockKeys: Set<String> = []
    public var hideEarlier: Bool { didSet { userDefaults.set(hideEarlier, forKey: key + ".hideEarlier") } }
    public var viewMode: CalendarViewMode { didSet { userDefaults.set(viewMode.rawValue, forKey: key + ".mode") } }

    private let userDefaults: UserDefaults
    private let key: String

    public init(userDefaults: UserDefaults = .standard, key: String = CalendarPreferencesStore.storageKey) {
        self.userDefaults = userDefaults
        self.key = key
        self.hideEarlier = userDefaults.object(forKey: key + ".hideEarlier") as? Bool ?? true
        self.viewMode = (userDefaults.string(forKey: key + ".mode")).flatMap(CalendarViewMode.init(rawValue:)) ?? .month
        let decoder = JSONDecoder()
        if let d = userDefaults.data(forKey: key + ".slots"), let v = try? decoder.decode([RecurringSlot].self, from: d) { slots = v }
        if let d = userDefaults.data(forKey: key + ".styles"), let v = try? decoder.decode([String: CalendarKindStyle].self, from: d) { styleOverrides = v }
        if let d = userDefaults.data(forKey: key + ".hidden"), let v = try? decoder.decode(Set<CalendarEventKind>.self, from: d) { hiddenKinds = v }
        if let d = userDefaults.data(forKey: key + ".accepted"), let v = try? decoder.decode([StudyBlock].self, from: d) { acceptedBlocks = v }
        skippedBlockKeys = Set(userDefaults.stringArray(forKey: key + ".skipped") ?? [])
    }

    // Styles ("Change colours and shapes", "Reset {kind}")

    public func style(for kind: CalendarEventKind) -> CalendarKindStyle {
        styleOverrides[kind.rawValue] ?? CalendarKindStyle(colorHex: kind.defaultColorHex, shape: kind.defaultShape)
    }

    public func setColor(_ hex: String, for kind: CalendarEventKind) {
        var s = style(for: kind)
        s.colorHex = hex
        styleOverrides[kind.rawValue] = s
        persist(styleOverrides, ".styles")
    }

    public func setShape(_ shape: CalendarMarkShape, for kind: CalendarEventKind) {
        var s = style(for: kind)
        s.shape = shape
        styleOverrides[kind.rawValue] = s
        persist(styleOverrides, ".styles")
    }

    public func resetStyle(for kind: CalendarEventKind) {
        styleOverrides[kind.rawValue] = nil
        persist(styleOverrides, ".styles")
    }

    public func isCustomized(_ kind: CalendarEventKind) -> Bool { styleOverrides[kind.rawValue] != nil }

    // "This month · tap one to hide it"

    public func toggleHidden(_ kind: CalendarEventKind) {
        if hiddenKinds.contains(kind) { hiddenKinds.remove(kind) } else { hiddenKinds.insert(kind) }
        persist(hiddenKinds, ".hidden")
    }

    // Recurring slots ("Add to every {day}" / "Delete from every {day}")

    @discardableResult
    public func addSlot(title: String, weekday: Int, startMinutes: Int, endMinutes: Int) -> UUID? {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, endMinutes > startMinutes else { return nil }
        let slot = RecurringSlot(title: cleaned, weekday: weekday, startMinutes: startMinutes, endMinutes: endMinutes)
        slots.append(slot)
        slots.sort { ($0.weekday, $0.startMinutes) < ($1.weekday, $1.startMinutes) }
        persist(slots, ".slots")
        return slot.id
    }

    public func removeSlot(id: UUID) {
        slots.removeAll { $0.id == id }
        persist(slots, ".slots")
    }

    // Study plan decisions

    public func accept(_ block: StudyBlock) {
        guard !acceptedBlocks.contains(where: { $0.key == block.key }) else { return }
        acceptedBlocks.append(block)
        acceptedBlocks.sort { $0.start < $1.start }
        persist(acceptedBlocks, ".accepted")
    }

    public func acceptAll(_ blocks: [StudyBlock]) {
        for b in blocks where !acceptedBlocks.contains(where: { $0.key == b.key }) {
            acceptedBlocks.append(b)
        }
        acceptedBlocks.sort { $0.start < $1.start }
        persist(acceptedBlocks, ".accepted")
    }

    /// "Skip this time": the planner looks for another time for that item.
    public func skip(_ block: StudyBlock) {
        skippedBlockKeys.insert(block.key)
        userDefaults.set(Array(skippedBlockKeys).sorted(), forKey: key + ".skipped")
    }

    /// "Remove from plan": drops an accepted block and never proposes that exact time again.
    public func removeFromPlan(_ block: StudyBlock) {
        acceptedBlocks.removeAll { $0.key == block.key }
        persist(acceptedBlocks, ".accepted")
        skip(block)
    }

    private func persist<T: Encodable>(_ value: T, _ suffix: String) {
        if let data = try? JSONEncoder().encode(value) {
            userDefaults.set(data, forKey: key + suffix)
        }
    }
}

// MARK: - Aggregation input

public struct CalendarEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: CalendarEventKind
    public let title: String
    public let subtitle: String
    public let start: Date
    public let end: Date?
    public let isDone: Bool
    /// Source references so the UI can act on the row.
    public let todoID: UUID?
    public let slotID: UUID?
    public let block: StudyBlock?

    public init(
        id: String,
        kind: CalendarEventKind,
        title: String,
        subtitle: String = "",
        start: Date,
        end: Date? = nil,
        isDone: Bool = false,
        todoID: UUID? = nil,
        slotID: UUID? = nil,
        block: StudyBlock? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.start = start
        self.end = end
        self.isDone = isDone
        self.todoID = todoID
        self.slotID = slotID
        self.block = block
    }

    /// Ended (or a past due point) relative to `now`, for "Hide earlier".
    public func isEarlier(than now: Date) -> Bool { (end ?? start) < now }
}

public struct AgendaSources: Sendable {
    public var classes: [ClassSession]
    public var slots: [RecurringSlot]
    public var lmsDeadlines: [AcademicDeadline]
    public var localDeadlines: [LocalDeadline]
    public var todos: [TodoItem]
    public var acceptedBlocks: [StudyBlock]

    public init(
        classes: [ClassSession] = [],
        slots: [RecurringSlot] = [],
        lmsDeadlines: [AcademicDeadline] = [],
        localDeadlines: [LocalDeadline] = [],
        todos: [TodoItem] = [],
        acceptedBlocks: [StudyBlock] = []
    ) {
        self.classes = classes
        self.slots = slots
        self.lmsDeadlines = lmsDeadlines
        self.localDeadlines = localDeadlines
        self.todos = todos
        self.acceptedBlocks = acceptedBlocks
    }

    /// Source keys for `lmsDeadlines` so auto-imported To-dos (`TodoItem.sourceID`) are not double-counted.
    func lmsSourceKeys() -> Set<String> {
        var keys = Set<String>()
        keys.reserveCapacity(lmsDeadlines.count * 2)
        for d in lmsDeadlines {
            keys.insert(d.id)
            keys.insert("\(d.campus.rawValue):\(d.id)")
        }
        return keys
    }
}

public enum ExamDetector {
    static let keywords = ["uts", "uas", "ujian", "exam", "midterm", "final", "quiz", "kuis", "kuiz", "tes ", "test"]

    public static func isExam(_ title: String) -> Bool {
        let t = " " + title.lowercased() + " "
        return keywords.contains { t.contains(" " + $0) || t.contains($0 + " ") }
    }
}

// MARK: - Calendar aggregator

public struct CalendarAggregator: Sendable {
    public let calendar: Calendar

    public init(calendar: Calendar = .current) {
        var cal = calendar
        cal.firstWeekday = 2 // Monday-first weeks, like Lumi (Indonesian locale).
        self.calendar = cal
    }

    /// Every event that falls on `day`, sorted by start.
    public func events(on day: Date, sources: AgendaSources, hidden: Set<CalendarEventKind> = []) -> [CalendarEvent] {
        let start = calendar.startOfDay(for: day)
        let weekday = calendar.component(.weekday, from: start)
        var out: [CalendarEvent] = []

        for c in sources.classes where c.weekday == weekday {
            let s = at(minutes: c.startHour * 60 + c.startMinute, on: start)
            let e = at(minutes: c.endHour * 60 + c.endMinute, on: start)
            out.append(CalendarEvent(id: "class:\(c.id):\(Int(s.timeIntervalSince1970))", kind: .classSession,
                                     title: c.courseName, subtitle: c.location, start: s, end: e))
        }
        for slot in sources.slots where slot.weekday == weekday {
            let s = at(minutes: slot.startMinutes, on: start)
            let e = at(minutes: slot.endMinutes, on: start)
            out.append(CalendarEvent(id: "slot:\(slot.id):\(Int(s.timeIntervalSince1970))", kind: .slot,
                                     title: slot.title, start: s, end: e, slotID: slot.id))
        }
        for d in sources.lmsDeadlines where calendar.isDate(d.dueDate, inSameDayAs: start) {
            out.append(CalendarEvent(id: "lms:\(d.id)", kind: ExamDetector.isExam(d.title) ? .exam : .lmsDue,
                                     title: d.title, subtitle: d.courseName, start: d.dueDate, isDone: d.isSubmitted))
        }
        for d in sources.localDeadlines where calendar.isDate(d.dueDate, inSameDayAs: start) {
            out.append(CalendarEvent(id: "dl:\(d.id)", kind: ExamDetector.isExam(d.title) ? .exam : .deadline,
                                     title: d.title, subtitle: d.course, start: d.dueDate, isDone: d.isDone))
        }
        let lmsKeys = sources.lmsSourceKeys()
        for t in sources.todos {
            guard let due = t.dueDate, calendar.isDate(due, inSameDayAs: start) else { continue }
            if let sourceID = t.sourceID, lmsKeys.contains(sourceID) { continue }
            out.append(CalendarEvent(id: "todo:\(t.id)", kind: .todo, title: t.title, subtitle: t.notes,
                                     start: due, isDone: t.isDone, todoID: t.id))
        }
        for b in sources.acceptedBlocks where calendar.isDate(b.start, inSameDayAs: start) {
            out.append(CalendarEvent(id: "plan:\(b.key)", kind: .studyPlan, title: b.title,
                                     start: b.start, end: b.end, block: b))
        }
        return out
            .filter { !hidden.contains($0.kind) }
            .sorted { ($0.start, $0.kind.rawValue, $0.title) < ($1.start, $1.kind.rawValue, $1.title) }
    }

    /// Kinds present on a day (drives the dots/badges under each date).
    public func kinds(on day: Date, sources: AgendaSources, hidden: Set<CalendarEventKind> = []) -> [CalendarEventKind] {
        let present = Set(events(on: day, sources: sources, hidden: hidden).map(\.kind))
        return CalendarEventKind.allCases.filter(present.contains)
    }

    /// Kinds present anywhere in the month of `day` (legend "This month · tap one to hide it"; ignores hidden).
    public func kindsInMonth(of day: Date, sources: AgendaSources) -> [CalendarEventKind] {
        var present = Set<CalendarEventKind>()
        for d in daysInMonth(of: day) {
            present.formUnion(events(on: d, sources: sources).map(\.kind))
        }
        return CalendarEventKind.allCases.filter(present.contains)
    }

    /// 6×7 grid (Monday-first) covering the month of `day`; days outside the month are included for context.
    public func monthGrid(for day: Date) -> [[Date]] {
        let first = startOfMonth(day)
        let weekdayOfFirst = calendar.component(.weekday, from: first)
        let lead = (weekdayOfFirst - calendar.firstWeekday + 7) % 7
        let gridStart = calendar.date(byAdding: .day, value: -lead, to: first)!
        return (0..<6).map { row in
            (0..<7).map { col in calendar.date(byAdding: .day, value: row * 7 + col, to: gridStart)! }
        }
    }

    /// Monday-first week containing `day`.
    public func weekDays(containing day: Date) -> [Date] {
        let start = calendar.startOfDay(for: day)
        let weekday = calendar.component(.weekday, from: start)
        let lead = (weekday - calendar.firstWeekday + 7) % 7
        let monday = calendar.date(byAdding: .day, value: -lead, to: start)!
        return (0..<7).map { calendar.date(byAdding: .day, value: $0, to: monday)! }
    }

    public func daysInMonth(of day: Date) -> [Date] {
        let first = startOfMonth(day)
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        return (0..<count).map { calendar.date(byAdding: .day, value: $0, to: first)! }
    }

    public func startOfMonth(_ day: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: day)) ?? calendar.startOfDay(for: day)
    }

    public func shift(_ day: Date, mode: CalendarViewMode, by step: Int) -> Date {
        switch mode {
        case .month: return calendar.date(byAdding: .month, value: step, to: startOfMonth(day))!
        case .week: return calendar.date(byAdding: .day, value: 7 * step, to: day)!
        case .day: return calendar.date(byAdding: .day, value: step, to: day)!
        }
    }

    /// Splits a day's events into those already over and the rest ("Hide earlier" / "{n} earlier").
    public func splitEarlier(_ events: [CalendarEvent], day: Date, now: Date) -> (earlier: [CalendarEvent], upcoming: [CalendarEvent]) {
        guard calendar.isDate(day, inSameDayAs: now) else {
            return day < now ? (events, []) : ([], events)
        }
        return (events.filter { $0.isEarlier(than: now) }, events.filter { !$0.isEarlier(than: now) })
    }

    func at(minutes: Int, on day: Date) -> Date {
        calendar.date(byAdding: .minute, value: minutes, to: calendar.startOfDay(for: day))!
    }
}

// MARK: - Study planner ("Suggest study plans")

public struct StudyDueProgress: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let dueDate: Date
    public let doneMinutes: Int
    public let needMinutes: Int
    public let plannedMinutes: Int
    public let shortMinutes: Int
}

public struct StudyPlanSummary: Equatable, Sendable {
    public let proposals: [StudyBlock]
    public let accepted: [StudyBlock]
    public let dueThisWeek: [StudyDueProgress]

    public var totalShortMinutes: Int { dueThisWeek.reduce(0) { $0 + $1.shortMinutes } }
}

public struct StudyPlanner: Sendable {
    public static let needMinutesPerItem = 120
    public static let blockMinutes = 60
    public static let dayStartMinutes = 8 * 60
    public static let dayEndMinutes = 22 * 60
    static let stepMinutes = 30

    public let calendar: Calendar

    public init(calendar: Calendar = .current) {
        var cal = calendar
        cal.firstWeekday = 2
        self.calendar = cal
    }

    public struct DueItem: Equatable, Sendable {
        public let id: String
        public let title: String
        public let dueDate: Date
    }

    /// Open items due between now and the end of this (Monday-first) week.
    public func dueThisWeek(sources: AgendaSources, now: Date) -> [DueItem] {
        let weekEnd = CalendarAggregator(calendar: calendar).weekDays(containing: now).last.map {
            calendar.date(byAdding: .day, value: 1, to: $0)!
        } ?? now
        var items: [DueItem] = []
        for d in sources.lmsDeadlines where !d.isSubmitted && d.dueDate > now && d.dueDate <= weekEnd {
            items.append(DueItem(id: "lms:\(d.id)", title: d.title, dueDate: d.dueDate))
        }
        for d in sources.localDeadlines where !d.isDone && d.dueDate > now && d.dueDate <= weekEnd {
            items.append(DueItem(id: "dl:\(d.id)", title: d.title, dueDate: d.dueDate))
        }
        let lmsKeys = sources.lmsSourceKeys()
        for t in sources.todos {
            guard !t.isDone, let due = t.dueDate, due > now, due <= weekEnd else { continue }
            if let sourceID = t.sourceID, lmsKeys.contains(sourceID) { continue }
            items.append(DueItem(id: "todo:\(t.id)", title: t.title, dueDate: due))
        }
        return items.sorted { ($0.dueDate, $0.id) < ($1.dueDate, $1.id) }
    }

    public func plan(sources: AgendaSources, now: Date, skippedKeys: Set<String>) -> StudyPlanSummary {
        let agg = CalendarAggregator(calendar: calendar)
        let items = dueThisWeek(sources: sources, now: now)
        var busy: [(Date, Date)] = []
        var proposals: [StudyBlock] = []
        var progress: [StudyDueProgress] = []

        func dayBusy(_ day: Date) -> [(Date, Date)] {
            let weekday = calendar.component(.weekday, from: day)
            var out: [(Date, Date)] = []
            for c in sources.classes where c.weekday == weekday {
                out.append((agg.at(minutes: c.startHour * 60 + c.startMinute, on: day),
                            agg.at(minutes: c.endHour * 60 + c.endMinute, on: day)))
            }
            for s in sources.slots where s.weekday == weekday {
                out.append((agg.at(minutes: s.startMinutes, on: day), agg.at(minutes: s.endMinutes, on: day)))
            }
            return out
        }
        busy.append(contentsOf: sources.acceptedBlocks.map { ($0.start, $0.end) })

        for item in items {
            let accepted = sources.acceptedBlocks.filter { $0.itemID == item.id }
            let acceptedMinutes = accepted.reduce(0) { $0 + $1.minutes }
            let doneMinutes = accepted.filter { $0.end <= now }.reduce(0) { $0 + $1.minutes }
            var remaining = max(0, Self.needMinutesPerItem - acceptedMinutes)
            var planned = 0

            var cursor = roundUp(now)
            while remaining > 0 && cursor < item.dueDate {
                let day = calendar.startOfDay(for: cursor)
                let minuteOfDay = calendar.dateComponents([.minute], from: day, to: cursor).minute ?? 0
                if minuteOfDay < Self.dayStartMinutes {
                    cursor = agg.at(minutes: Self.dayStartMinutes, on: day)
                    continue
                }
                let length = min(Self.blockMinutes, remaining)
                let end = cursor.addingTimeInterval(Double(length) * 60)
                if minuteOfDay + length > Self.dayEndMinutes {
                    cursor = agg.at(minutes: Self.dayStartMinutes, on: calendar.date(byAdding: .day, value: 1, to: day)!)
                    continue
                }
                let block = StudyBlock(itemID: item.id, title: item.title, start: cursor, end: end)
                let blockers = busy + dayBusy(day) + proposals.map { ($0.start, $0.end) }
                let overlaps = blockers.contains { $0.0 < end && cursor < $0.1 }
                if end <= item.dueDate && !overlaps && !skippedKeys.contains(block.key) {
                    proposals.append(block)
                    remaining -= length
                    planned += length
                    cursor = end
                } else {
                    cursor = cursor.addingTimeInterval(Double(Self.stepMinutes) * 60)
                }
            }
            progress.append(StudyDueProgress(
                id: item.id,
                title: item.title,
                dueDate: item.dueDate,
                doneMinutes: doneMinutes,
                needMinutes: Self.needMinutesPerItem,
                plannedMinutes: acceptedMinutes + planned,
                shortMinutes: remaining
            ))
        }
        return StudyPlanSummary(
            proposals: proposals,
            accepted: sources.acceptedBlocks.sorted { $0.start < $1.start },
            dueThisWeek: progress
        )
    }

    private func roundUp(_ date: Date) -> Date {
        let step = Double(Self.stepMinutes * 60)
        return Date(timeIntervalSince1970: (date.timeIntervalSince1970 / step).rounded(.up) * step)
    }
}

// MARK: - Today agenda

public enum TodayDueStatus: String, Equatable, Sendable {
    case overdue, notSubmitted, draft, submitted, open
}

public struct TodayScheduleRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: CalendarEventKind
    public let title: String
    public let subtitle: String
    public let start: Date
    public let end: Date
    public let isNow: Bool
    /// Proposed (not yet accepted) "Suggested study time".
    public let isSuggestion: Bool
    public let block: StudyBlock?
}

public struct TodayDueRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let course: String
    public let dueDate: Date
    public let status: TodayDueStatus
    public let isLMS: Bool
    public let localDeadlineID: UUID?
}

public struct TodayAgenda: Equatable, Sendable {
    public let schedule: [TodayScheduleRow]
    public let dueSoon: [TodayDueRow]
    public let exams: [TodayDueRow]
    public let todos: [TodoItem]
    public let todoTotal: Int
    public let daylightHoursLeft: Int?
    public let nothingTomorrow: Bool
    public let needsCampusSetup: Bool

    public var isEmpty: Bool { schedule.isEmpty && dueSoon.isEmpty && exams.isEmpty && todos.isEmpty }
}

public struct TodayAgendaBuilder: Sendable {
    public static let dueSoonWindow: TimeInterval = 72 * 3600
    public static let overdueGrace: TimeInterval = 24 * 3600
    public static let examWindow: TimeInterval = 7 * 86_400
    public static let todoPreviewLimit = 4

    public let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    public func build(
        sources: AgendaSources,
        now: Date,
        suggestions: [StudyBlock] = [],
        sunset: Date? = nil,
        campusReady: Bool = true
    ) -> TodayAgenda {
        let agg = CalendarAggregator(calendar: calendar)

        // Schedule: classes, weekly slots and accepted study blocks not over yet, plus today's suggestions.
        var schedule: [TodayScheduleRow] = agg.events(on: now, sources: sources)
            .filter { [.classSession, .slot, .studyPlan].contains($0.kind) }
            .compactMap { e in
                guard let end = e.end, end > now else { return nil }
                return TodayScheduleRow(id: e.id, kind: e.kind, title: e.title, subtitle: e.subtitle,
                                        start: e.start, end: end, isNow: e.start <= now && now < end,
                                        isSuggestion: false, block: e.block)
            }
        for s in suggestions where calendar.isDate(s.start, inSameDayAs: now) && s.end > now {
            schedule.append(TodayScheduleRow(id: "suggest:\(s.key)", kind: .studyPlan, title: s.title, subtitle: "",
                                             start: s.start, end: s.end, isNow: false, isSuggestion: true, block: s))
        }
        schedule.sort { $0.start < $1.start }

        // Due soon (+ exams split out).
        var due: [TodayDueRow] = []
        for d in sources.lmsDeadlines {
            let delta = d.dueDate.timeIntervalSince(now)
            guard delta >= -Self.overdueGrace, delta <= Self.examWindow else { continue }
            let status: TodayDueStatus
            switch d.submissionStatus {
            case .submitted, .graded: status = .submitted
            case .draft: status = delta < 0 ? .overdue : .draft
            default: status = delta < 0 ? .overdue : .notSubmitted
            }
            due.append(TodayDueRow(id: "lms:\(d.id)", title: d.title, course: d.courseName, dueDate: d.dueDate,
                                   status: status, isLMS: true, localDeadlineID: nil))
        }
        for d in sources.localDeadlines where !d.isDone {
            let delta = d.dueDate.timeIntervalSince(now)
            guard delta >= -Self.overdueGrace, delta <= Self.examWindow else { continue }
            due.append(TodayDueRow(id: "dl:\(d.id)", title: d.title, course: d.course, dueDate: d.dueDate,
                                   status: delta < 0 ? .overdue : .open, isLMS: false, localDeadlineID: d.id))
        }
        due.sort { $0.dueDate < $1.dueDate }
        let exams = due.filter { ExamDetector.isExam($0.title) && $0.status != .submitted }
        let examIDs = Set(exams.map(\.id))
        let dueSoon = due.filter { !examIDs.contains($0.id) && $0.dueDate.timeIntervalSince(now) <= Self.dueSoonWindow }

        // To-dos: overdue and due today first, then undated, then later.
        let open = sources.todos.filter { !$0.isDone }
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        func rank(_ t: TodoItem) -> Int {
            guard let due = t.dueDate else { return 1 }
            return due < endOfToday ? 0 : 2
        }
        let todos = open.enumerated()
            .sorted { a, b in
                let ra = rank(a.element), rb = rank(b.element)
                if ra != rb { return ra < rb }
                if ra == 0 || ra == 2, let da = a.element.dueDate, let db = b.element.dueDate, da != db { return da < db }
                return a.offset < b.offset
            }
            .map(\.element)

        // Evening lines.
        var daylight: Int?
        if schedule.isEmpty, let sunset, sunset > now {
            let hours = Int(sunset.timeIntervalSince(now) / 3600)
            daylight = hours >= 1 ? hours : nil
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let hour = calendar.component(.hour, from: now)
        let nothingTomorrow = hour >= 18 && agg.events(on: tomorrow, sources: sources).isEmpty

        return TodayAgenda(
            schedule: schedule,
            dueSoon: dueSoon,
            exams: exams,
            todos: Array(todos.prefix(Self.todoPreviewLimit)),
            todoTotal: open.count,
            daylightHoursLeft: daylight,
            nothingTomorrow: nothingTomorrow,
            needsCampusSetup: !campusReady
        )
    }
}
