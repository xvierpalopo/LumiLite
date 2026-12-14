import Foundation

public enum BriefingKind: String, Equatable, Sendable {
    case hello
    case back
}

public struct BriefingAgendaItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let timeLabel: String
    public let title: String
    public let subtitle: String
    public let isUrgent: Bool
    public let targetPage: LumiPage
    public let sortDate: Date

    public init(
        id: String,
        timeLabel: String,
        title: String,
        subtitle: String,
        isUrgent: Bool = false,
        targetPage: LumiPage = .deadlines,
        sortDate: Date = Date()
    ) {
        self.id = id
        self.timeLabel = timeLabel
        self.title = title
        self.subtitle = subtitle
        self.isUrgent = isUrgent
        self.targetPage = targetPage
        self.sortDate = sortDate
    }
}

public struct BriefingCardState: Equatable, Sendable {
    public let kind: BriefingKind
    public let lastActiveAt: Date
    public let generatedAt: Date
    public let userName: String
    public let items: [BriefingAgendaItem]

    public init(
        kind: BriefingKind,
        lastActiveAt: Date,
        generatedAt: Date = Date(),
        userName: String,
        items: [BriefingAgendaItem]
    ) {
        self.kind = kind
        self.lastActiveAt = lastActiveAt
        self.generatedAt = generatedAt
        self.userName = userName
        self.items = items
    }

    public func greetingHeadline(language: AppLanguage = .en) -> String {
        let hour = Calendar.current.component(.hour, from: generatedAt)
        let isID = language == .id
        let base: String
        switch hour {
        case 4..<11:
            base = isID ? "Selamat pagi" : "Good morning"
        case 11..<18:
            base = isID ? "Selamat siang" : "Good afternoon"
        case 18..<22:
            base = isID ? "Selamat malam" : "Good evening"
        default:
            base = isID ? "Masih begadang" : "Late one tonight"
        }
        let cleaned = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "\(base)." : "\(base), \(cleaned)."
    }

    public func lastHerePrefix(clock24: Bool = true, language: AppLanguage = .en) -> String {
        let fmt = DateFormatter()
        fmt.locale = language.locale
        fmt.dateFormat = clock24 ? "HH:mm" : "h:mm a"
        let timeStr = fmt.string(from: lastActiveAt)
        let cal = Calendar.current
        let isID = language == .id

        if cal.isDate(lastActiveAt, inSameDayAs: generatedAt) {
            return isID ? "Terakhir di sini pukul \(timeStr)" : "Last here at \(timeStr)"
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: generatedAt),
           cal.isDate(lastActiveAt, inSameDayAs: yesterday) {
            return isID ? "Terakhir di sini kemarin pukul \(timeStr)" : "Last here yesterday at \(timeStr)"
        }
        let dayFmt = DateFormatter()
        dayFmt.locale = language.locale
        dayFmt.dateFormat = "EEE"
        let weekday = dayFmt.string(from: lastActiveAt)
        return isID ? "Terakhir di sini hari \(weekday) pukul \(timeStr)" : "Last here on \(weekday) at \(timeStr)"
    }

    public func needsCountLabel(language: AppLanguage = .en) -> String? {
        guard !items.isEmpty else { return nil }
        let isID = language == .id
        if isID {
            return "\(items.count) perlu kamu"
        }
        return items.count == 1 ? "1 needs you" : "\(items.count) needs you"
    }

    public func summarySubtitle(clock24: Bool = true, language: AppLanguage = .en) -> String {
        let prefix = lastHerePrefix(clock24: clock24, language: language)
        if let countLabel = needsCountLabel(language: language) {
            return "\(prefix) · \(countLabel)"
        }
        let calm = language == .id
            ? "Tidak ada tenggat hari ini, santai saja."
            : "Nothing due today, so take it easy."
        return "\(prefix). \(calm)"
    }

    public var isDaytime: Bool {
        let hour = Calendar.current.component(.hour, from: generatedAt)
        return hour >= 6 && hour < 18
    }
}

public enum BriefingBuilder {
    public static func resolveFirstName(
        callMe: String,
        lmsFullName: String?,
        systemUserName: String = NSFullUserName()
    ) -> String {
        let candidates = [callMe, lmsFullName ?? "", systemUserName]
        for raw in candidates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? trimmed
            }
        }
        return ""
    }

    public static func build(
        kind: BriefingKind = .hello,
        lastActiveAt: Date,
        now: Date = Date(),
        callMe: String = "",
        lmsFullName: String? = nil,
        systemUserName: String = NSFullUserName(),
        lmsDeadlines: [AcademicDeadline] = [],
        localDeadlines: [LocalDeadline] = [],
        classSessions: [ClassSession] = [],
        uiFacultyMode: UIFacultyMode = .fasilkom,
        clock24: Bool = true,
        language: AppLanguage = .en
    ) -> BriefingCardState {
        let firstName = resolveFirstName(
            callMe: callMe,
            lmsFullName: lmsFullName,
            systemUserName: systemUserName
        )
        let isID = language == .id
        let cal = Calendar.current
        let todayWeekday = cal.component(.weekday, from: now)

        let timeFmt = DateFormatter()
        timeFmt.locale = language.locale
        timeFmt.dateFormat = clock24 ? "HH:mm" : "h:mm a"

        var items: [BriefingAgendaItem] = []

        // 1. Today's upcoming or active class sessions (ready for Phase 2B ScheduleProvider)
        for session in classSessions where session.weekday == todayWeekday {
            var comps = cal.dateComponents([.year, .month, .day], from: now)
            comps.hour = session.startHour
            comps.minute = session.startMinute
            guard let startDate = cal.date(from: comps) else { continue }
            var endComps = comps
            endComps.hour = session.endHour
            endComps.minute = session.endMinute
            let endDate = cal.date(from: endComps) ?? startDate.addingTimeInterval(3600)

            guard endDate > now, startDate.timeIntervalSince(now) <= 6 * 3600 else { continue }
            let timeLabel = startDate <= now ? (isID ? "Sekarang" : "Now") : timeFmt.string(from: startDate)
            let subtitleParts = [session.courseCode, session.location].filter { !$0.isEmpty }
            items.append(
                BriefingAgendaItem(
                    id: "cls-\(session.id)",
                    timeLabel: timeLabel,
                    title: session.courseName,
                    subtitle: subtitleParts.isEmpty ? session.campus.scheduleName(uiFacultyMode: uiFacultyMode) : subtitleParts.joined(separator: " · "),
                    isUrgent: startDate <= now,
                    targetPage: .classes,
                    sortDate: startDate
                )
            )
        }

        // 2. Active LMS deadlines (overdue within 6h or due within 24h)
        let activeLMS = lmsDeadlines.filter { !$0.isSubmitted }.filter { dl in
            let delta = dl.dueDate.timeIntervalSince(now)
            return delta >= -6 * 3600 && delta <= 24 * 3600
        }
        for dl in activeLMS {
            let delta = dl.dueDate.timeIntervalSince(now)
            let course = dl.courseCode.isEmpty ? dl.courseName : dl.courseCode
            let sub: String
            if dl.submissionStatus == .draft {
                sub = isID ? "\(course) · masih draf" : "\(course) · still a draft"
            } else {
                let source = dl.resolvedSourceName
                sub = course.isEmpty ? source : "\(course) · \(source)"
            }
            items.append(
                BriefingAgendaItem(
                    id: "lms-\(dl.id)",
                    timeLabel: compactDueLabel(delta: delta, dueDate: dl.dueDate, timeFormatter: timeFmt, isID: isID),
                    title: dl.title,
                    subtitle: sub,
                    isUrgent: delta <= 3 * 3600,
                    targetPage: .deadlines,
                    sortDate: dl.dueDate
                )
            )
        }

        // 3. Local manual deadlines (due within 24h)
        let activeLocal = localDeadlines.filter { !$0.isDone }.filter { dl in
            let delta = dl.dueDate.timeIntervalSince(now)
            return delta >= -6 * 3600 && delta <= 24 * 3600
        }
        for dl in activeLocal {
            let delta = dl.dueDate.timeIntervalSince(now)
            items.append(
                BriefingAgendaItem(
                    id: "loc-\(dl.id.uuidString)",
                    timeLabel: compactDueLabel(delta: delta, dueDate: dl.dueDate, timeFormatter: timeFmt, isID: isID),
                    title: dl.title,
                    subtitle: dl.course.isEmpty ? (isID ? "Deadline-mu" : "Your deadline") : dl.course,
                    isUrgent: delta <= 3 * 3600,
                    targetPage: .deadlist,
                    sortDate: dl.dueDate
                )
            )
        }

        items.sort { $0.sortDate < $1.sortDate }

        return BriefingCardState(
            kind: kind,
            lastActiveAt: lastActiveAt,
            generatedAt: now,
            userName: firstName,
            items: items
        )
    }

    public static func samplePreview(
        campus: CampusProfile,
        uiFacultyMode: UIFacultyMode = .fasilkom,
        callMe: String = "",
        lmsFullName: String? = nil,
        now: Date = Date(),
        language: AppLanguage = .en
    ) -> BriefingCardState {
        let isID = language == .id
        let firstName = resolveFirstName(callMe: callMe, lmsFullName: lmsFullName)
        let lastHere = now.addingTimeInterval(-42 * 60)
        let isUINonFasilkom = (campus == .ui && uiFacultyMode == .nonFasilkom)
        let sampleItems: [BriefingAgendaItem] = [
            BriefingAgendaItem(
                id: "preview-1",
                timeLabel: isID ? "2j" : "2h",
                title: isUINonFasilkom
                    ? (isID ? "Tugas MPKT: Analisis Kasus" : "MPKT Assignment: Case Analysis")
                    : (isID ? "Tugas 2: Query Optimization" : "Assignment 2: Query Optimization"),
                subtitle: isUINonFasilkom
                    ? (isID ? "MPKT · EMAS 3 · masih draf" : "MPKT · EMAS 3 · still a draft")
                    : (isID ? "Basis Data · masih draf" : "Database Systems · still a draft"),
                isUrgent: true,
                targetPage: .deadlines,
                sortDate: now.addingTimeInterval(2 * 3600)
            ),
            BriefingAgendaItem(
                id: "preview-2",
                timeLabel: "13:00",
                title: isUINonFasilkom
                    ? (isID ? "Pengantar Ilmu Ekonomi" : "Intro to Economics")
                    : (isID ? "Sistem Operasi" : "Operating Systems"),
                subtitle: {
                    switch campus {
                    case .ui:
                        return uiFacultyMode == .nonFasilkom
                            ? "SIAK NG · Gedung B 204"
                            : "SLCM · Ruang 2301"
                    case .ugm: return "SIMASTER · Ruang S2.104"
                    case .itb: return "SIX · Labtek V 7602"
                    }
                }(),
                isUrgent: false,
                targetPage: .classes,
                sortDate: now.addingTimeInterval(4 * 3600)
            )
        ]
        return BriefingCardState(
            kind: .hello,
            lastActiveAt: lastHere,
            generatedAt: now,
            userName: firstName,
            items: sampleItems
        )
    }

    private static func compactDueLabel(
        delta: TimeInterval,
        dueDate: Date,
        timeFormatter: DateFormatter,
        isID: Bool
    ) -> String {
        if delta <= 0 {
            return isID ? "Lewat" : "Overdue"
        }
        let mins = Int(delta / 60)
        if mins < 60 {
            return "\(max(1, mins))m"
        }
        let hrs = mins / 60
        if hrs <= 6 {
            return isID ? "\(hrs)j" : "\(hrs)h"
        }
        return timeFormatter.string(from: dueDate)
    }
}
