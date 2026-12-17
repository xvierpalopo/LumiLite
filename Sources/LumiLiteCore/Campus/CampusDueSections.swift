import Foundation

/// Campus sub-pages in Lumi's order (Classes · Due · Exams · Inbox), plus Grades and Forum.
public enum CampusSubPage: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case classes
    case due
    case exams
    case inbox
    case grades
    case forum

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .classes: return "book.closed.fill"
        case .due: return "checklist"
        case .exams: return "chair.fill"
        case .inbox: return "tray.fill"
        case .grades: return "rosette"
        case .forum: return "bubble.left.and.bubble.right.fill"
        }
    }

    public func title(isID: Bool, examPeriod: ExamPeriodKind? = nil) -> String {
        switch self {
        case .classes: return isID ? "Kelas" : "Classes"
        case .due: return "Due"
        case .exams: return examPeriod?.title(isID: isID) ?? (isID ? "Ujian" : "Exams")
        case .inbox: return "Inbox"
        case .grades: return isID ? "Nilai" : "Grades"
        case .forum: return "Forum"
        }
    }

    /// Visible sub-pages for a campus profile. Exams (SIBANGKU) only for Fasilkom UI; Inbox,
    /// Grades and Forum only where a Moodle LMS exists (UI, UGM), never for ITB.
    public static func visiblePages(campus: CampusProfile, uiFacultyMode: UIFacultyMode) -> [CampusSubPage] {
        var pages: [CampusSubPage] = [.classes, .due]
        if CampusExamsGate.isSibangkuAvailable(campus: campus, uiFacultyMode: uiFacultyMode) {
            pages.append(.exams)
        }
        if !CampusHubStore.sources(for: campus).isEmpty {
            pages.append(contentsOf: [.inbox, .grades, .forum])
        }
        return pages
    }

    public init(academicSubTab: AcademicHubSubTab) {
        switch academicSubTab {
        case .schedule: self = .classes
        case .tasks: self = .due
        }
    }

    public var academicSubTab: AcademicHubSubTab? {
        switch self {
        case .classes: return .schedule
        case .due: return .tasks
        default: return nil
        }
    }
}

public enum DueBucket: String, CaseIterable, Equatable, Sendable {
    case overdue
    case today
    case tomorrow
    case thisWeek
    case later

    public func title(isID: Bool) -> String {
        switch self {
        case .overdue: return isID ? "Terlambat" : "Overdue"
        case .today: return isID ? "Hari ini" : "Today"
        case .tomorrow: return isID ? "Besok" : "Tomorrow"
        case .thisWeek: return isID ? "Minggu ini" : "This week"
        case .later: return isID ? "Nanti" : "Later"
        }
    }
}

public struct DueSection: Equatable, Identifiable, Sendable {
    public let bucket: DueBucket
    public let items: [AcademicDeadline]
    public var id: String { bucket.rawValue }
}

public enum DueEmptyState: Equatable, Sendable {
    case none
    /// "Everything due is done"
    case allDone
    /// "Nothing due in the next two weeks"
    case nothingDue
}

public struct DueBoard: Equatable, Sendable {
    public let sections: [DueSection]
    public let assessments: [AcademicDeadline]
    public let submitted: [AcademicDeadline]
    public let emptyState: DueEmptyState

    public var openCount: Int { sections.reduce(0) { $0 + $1.items.count } + assessments.filter { !$0.isSubmitted }.count }

    /// Open items (including assessments such as quizzes, labs, and exams) that are overdue or due today.
    public func urgentBadgeCount(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let startTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let regularUrgent = sections
            .filter { $0.bucket == .overdue || $0.bucket == .today }
            .reduce(0) { $0 + $1.items.count }
        let assessmentUrgent = assessments
            .filter { !$0.isSubmitted && $0.dueDate < startTomorrow }
            .count
        return regularUrgent + assessmentUrgent
    }
}

/// Validates external URLs opened from Campus views so only `http`/`https` links with a host are opened.
public enum CampusSafeURL {
    public static func isAllowed(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        guard scheme == "https" || scheme == "http" else { return false }
        guard let host = url.host, !host.isEmpty else { return false }
        return true
    }
}

public enum CampusDueSections {
    private static let assessmentPattern = #"\b(uts|uas|ujian|exam|quiz|kuis|lab|praktikum|midterm|final)\b"#

    /// "Exams, quizzes & labs": Moodle quiz modules or titles that read like an assessment.
    public static func isAssessment(_ item: AcademicDeadline) -> Bool {
        if let url = item.sourceURL?.absoluteString.lowercased(), url.contains("/mod/quiz/") { return true }
        return item.title.range(of: assessmentPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Lumi Due layout: open items in Overdue/Today/Tomorrow/This week/Later (two-week horizon,
    /// overdue kept 14 days), assessments in their own block, then Submitted.
    public static func build(_ deadlines: [AcademicDeadline], now: Date = Date(), calendar: Calendar = .current) -> DueBoard {
        let horizon = now.addingTimeInterval(14 * 86_400)
        let overdueCutoff = now.addingTimeInterval(-14 * 86_400)
        let startToday = calendar.startOfDay(for: now)
        let startTomorrow = calendar.date(byAdding: .day, value: 1, to: startToday) ?? startToday
        let startDayAfter = calendar.date(byAdding: .day, value: 2, to: startToday) ?? startToday
        let endOfWeek = calendar.date(byAdding: .day, value: 7, to: startToday) ?? startToday

        let inWindow = deadlines.filter { $0.dueDate >= overdueCutoff && $0.dueDate <= horizon }
        let submitted = inWindow.filter(\.isSubmitted).sorted { $0.dueDate > $1.dueDate }
        let open = inWindow.filter { !$0.isSubmitted }
        let assessments = open.filter(isAssessment).sorted { $0.dueDate < $1.dueDate }
        let regular = open.filter { !isAssessment($0) }

        var buckets: [DueBucket: [AcademicDeadline]] = [:]
        for item in regular {
            let bucket: DueBucket
            if item.dueDate < now {
                bucket = .overdue
            } else if item.dueDate < startTomorrow {
                bucket = .today
            } else if item.dueDate < startDayAfter {
                bucket = .tomorrow
            } else if item.dueDate < endOfWeek {
                bucket = .thisWeek
            } else {
                bucket = .later
            }
            buckets[bucket, default: []].append(item)
        }
        let sections = DueBucket.allCases.compactMap { bucket -> DueSection? in
            guard let items = buckets[bucket], !items.isEmpty else { return nil }
            return DueSection(bucket: bucket, items: items.sorted { $0.dueDate < $1.dueDate })
        }

        let empty: DueEmptyState
        if !sections.isEmpty || !assessments.isEmpty {
            empty = .none
        } else if !submitted.isEmpty {
            empty = .allDone
        } else {
            empty = .nothingDue
        }
        return DueBoard(sections: sections, assessments: assessments, submitted: submitted, emptyState: empty)
    }

    /// "in 3h", "2 days ago"-style relative label used across Campus rows.
    public static func relative(_ date: Date, now: Date = Date(), isID: Bool) -> String {
        let delta = date.timeIntervalSince(now)
        let abs = Swift.abs(delta)
        let text: String
        if abs < 60 {
            return isID ? "Sekarang" : "Now"
        } else if abs < 3600 {
            text = "\(Int(abs / 60))m"
        } else if abs < 86_400 {
            let h = Int(abs / 3600)
            let m = Int(abs.truncatingRemainder(dividingBy: 3600) / 60)
            text = m > 0 && h < 6 ? (isID ? "\(h)j \(m)m" : "\(h)h \(m)m") : (isID ? "\(h)j" : "\(h)h")
        } else {
            let d = Int(abs / 86_400)
            text = isID ? "\(d) hari" : (d == 1 ? "1 day" : "\(d) days")
        }
        if delta >= 0 {
            return isID ? "\(text) lagi" : "in \(text)"
        }
        return isID ? "\(text) lalu" : "\(text) ago"
    }
}
