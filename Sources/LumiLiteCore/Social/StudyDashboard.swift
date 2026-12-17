import Foundation

/// Pure calculations behind Focus › Study, mirroring Lumi's `KR` helpers
/// (`Kc` day window, `Gc` streak, `qc` duration text, `cl` heat level, `ll` month grid, `ul` day line, `ol` label colour).
public struct StudyDashboard: Sendable {
    public struct Bar: Identifiable, Equatable, Sendable {
        public var id: String { day }
        public let day: String
        public let minutes: Int
        public let weekdayLetter: String
        public let isToday: Bool
        /// Bar height in 0…1 (Lumi: `max(m>0 ? 10% : 4%, m / max(30, peak))`).
        public let heightFraction: Double
    }

    public struct DaySegment: Identifiable, Equatable, Sendable {
        public var id: String { session.id }
        public let left: Double
        public let width: Double
        public let session: StudySessionRecord
    }

    public struct HistoryRow: Identifiable, Equatable, Sendable {
        public var id: String { session.id }
        /// Set on the first row of each day: the day key heading the group.
        public let dayHeader: String?
        public let session: StudySessionRecord
    }

    public let now: Date
    public let calendar: Calendar
    public let minutesByDay: [String: Int]
    public let subjectsByDay: [String: [String: Int]]
    public let sessions: [StudySessionRecord]
    /// Minutes of the running session not yet flushed into the day log.
    public let liveMinutes: Int

    public static let weekDays = 7
    public static let monthDays = 30

    public init(
        now: Date = Date(),
        calendar: Calendar = .current,
        daysByKey: [String: StudyDayRecord],
        sessions: [StudySessionRecord],
        activeSession: ActiveLocalStudySession? = nil
    ) {
        self.now = now
        self.calendar = calendar
        self.minutesByDay = daysByKey.mapValues(\.minutes)
        self.subjectsByDay = daysByKey.mapValues(\.subjects)
        self.sessions = sessions.sorted { $0.startedAt > $1.startedAt }
        if let activeSession {
            let total = Int(activeSession.totalElapsedSeconds(at: now) / 60)
            self.liveMinutes = max(0, total - activeSession.flushedMinutesToDay)
        } else {
            self.liveMinutes = 0
        }
    }

    // MARK: - Windows

    public var todayKey: String { SocialDateCodec.dayKey(for: now, calendar: calendar) }

    /// Lumi `Kc(now, n)`: the last `n` day keys, oldest first, ending today.
    public func lastDays(_ count: Int) -> [String] {
        let start = calendar.startOfDay(for: now)
        return (0..<max(0, count)).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: start).map { SocialDateCodec.dayKey(for: $0, calendar: calendar) }
        }
    }

    public func minutes(on day: String) -> Int {
        (minutesByDay[day] ?? 0) + (day == todayKey ? liveMinutes : 0)
    }

    // MARK: - Three stat cards

    public var todayMinutes: Int { minutes(on: todayKey) }

    /// Lumi "This week" = rolling last 7 days (including today and the live session).
    public var weekMinutes: Int { lastDays(Self.weekDays).reduce(0) { $0 + minutes(on: $1) } }

    /// Lumi `Gc`: consecutive active days ending today, or yesterday when today is still empty.
    public var dayStreak: Int {
        var log = minutesByDay
        if liveMinutes > 0 { log[todayKey, default: 0] += liveMinutes }
        return StudyLeaderboardCalculator.currentStreak(minutesByDay: log, now: now, calendar: calendar)
    }

    // MARK: - Week bars

    public func weekBars(isID: Bool) -> [Bar] {
        let days = lastDays(Self.weekDays)
        let values = days.map { minutes(on: $0) }
        let peak = Double(max(30, values.max() ?? 0))
        return zip(days, values).map { day, mins in
            let raw = Double(mins) / peak
            return Bar(
                day: day,
                minutes: mins,
                weekdayLetter: Self.weekdayLetter(for: day, isID: isID, calendar: calendar),
                isToday: day == todayKey,
                heightFraction: max(mins > 0 ? 0.10 : 0.04, min(raw, 1))
            )
        }
    }

    // MARK: - Month heat map

    /// Lumi `ll`: last 30 days laid out Monday-first in rows of 7, padded with nil.
    public var monthGrid: [[String?]] {
        let days = lastDays(Self.monthDays)
        guard let first = days.first, let firstDate = SocialDateCodec.date(fromDayKey: first, calendar: calendar) else { return [] }
        let lead = (calendar.component(.weekday, from: firstDate) + 5) % 7
        var cells: [String?] = Array(repeating: nil, count: lead) + days.map { Optional($0) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    public var monthPeak: Int { lastDays(Self.monthDays).map { minutes(on: $0) }.max() ?? 0 }

    /// Lumi `cl`: 0 empty, 1…4 by share of `max(120, peak)`.
    public static func heatLevel(minutes: Int, peak: Int) -> Int {
        guard minutes > 0 else { return 0 }
        let ratio = Double(minutes) / Double(max(120, peak))
        if ratio > 0.75 { return 4 }
        if ratio > 0.5 { return 3 }
        if ratio > 0.25 { return 2 }
        return 1
    }

    // MARK: - Picked day line & subjects

    /// Lumi `ul`: sessions of a day as fractions of 24 h for the `0 6 12 18 24` line.
    public func segments(on day: String) -> [DaySegment] {
        guard let dayStart = SocialDateCodec.date(fromDayKey: day, calendar: calendar) else { return [] }
        let span: Double = 86_400
        return sessions
            .filter { SocialDateCodec.dayKey(for: $0.startedAt, calendar: calendar) == day }
            .map { s in
                let start = max(0, s.startedAt.timeIntervalSince(dayStart))
                let end = min(span, start + Double(s.minutes) * 60)
                return DaySegment(left: start / span, width: max(0.004, (end - start) / span), session: s)
            }
            .sorted { $0.left < $1.left }
    }

    /// Lumi `de`: top 4 labels by minutes across the week or month window.
    public func topSubjects(month: Bool) -> [(label: String, minutes: Int)] {
        var totals: [String: Int] = [:]
        for day in lastDays(month ? Self.monthDays : Self.weekDays) {
            for (label, mins) in subjectsByDay[day] ?? [:] { totals[label, default: 0] += mins }
        }
        return totals.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(4).map { ($0.key, $0.value) }
    }

    // MARK: - History

    /// Newest first, a day header on the first row of each day; `limit` mirrors Lumi's `Show more` (+10).
    public func historyRows(limit: Int) -> [HistoryRow] {
        var rows: [HistoryRow] = []
        var lastDay: String?
        for s in sessions.prefix(max(0, limit)) {
            let day = SocialDateCodec.dayKey(for: s.startedAt, calendar: calendar)
            rows.append(HistoryRow(dayHeader: day == lastDay ? nil : day, session: s))
            lastDay = day
        }
        return rows
    }

    // MARK: - Text helpers

    /// Lumi `qc`: `0m`, `45m`, `2h`, `1h 20m`.
    public static func formatMinutes(_ minutes: Double) -> String {
        StudyStreakStats.formatMinutes(Int(minutes.rounded()))
    }

    /// Lumi `GR`: `Today`, `Yesterday`, otherwise `Thu, Dec 17` in the user's locale.
    public func dayLabel(_ day: String, isID: Bool, locale: Locale) -> String {
        if day == todayKey { return isID ? "Hari ini" : "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)),
           SocialDateCodec.dayKey(for: y, calendar: calendar) == day {
            return isID ? "Kemarin" : "Yesterday"
        }
        guard let date = SocialDateCodec.date(fromDayKey: day, calendar: calendar) else { return day }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f.string(from: date)
    }

    /// Lumi `UR`: single-letter weekday (S M T W T F S / M S S R K J S).
    public static func weekdayLetter(for day: String, isID: Bool, calendar: Calendar) -> String {
        guard let date = SocialDateCodec.date(fromDayKey: day, calendar: calendar) else { return "" }
        let idx = calendar.component(.weekday, from: date) - 1
        let en = ["S", "M", "T", "W", "T", "F", "S"]
        let id = ["M", "S", "S", "R", "K", "J", "S"]
        return (isID ? id : en)[max(0, min(6, idx))]
    }

    /// Monday-first header row for the month heat map (Lumi `WR`).
    public static func mondayFirstLetters(isID: Bool) -> [String] {
        isID ? ["S", "S", "R", "K", "J", "S", "M"] : ["M", "T", "W", "T", "F", "S", "S"]
    }

    /// Lumi `ol`: stable hue for a label (`hsl(h 65% 58%)`).
    public static func labelHue(_ label: String) -> Double {
        var t: UInt32 = 0
        for unit in label.utf16 { t = t &* 31 &+ UInt32(unit) }
        return Double(t % 360) / 360.0
    }
}

/// Study page presence card: `{n} studying now` with `{n} friend(s)` · `{n} in your groups`.
public struct StudyingNowSummary: Equatable, Sendable {
    public let faceIds: [String]
    public let friendCount: Int
    public let groupOnlyCount: Int

    public init(faceIds: [String], friendCount: Int, groupOnlyCount: Int) {
        self.faceIds = faceIds
        self.friendCount = friendCount
        self.groupOnlyCount = groupOnlyCount
    }

    public var total: Int { faceIds.count }

    public func title(isID: Bool) -> String {
        if total == 0 { return isID ? "Belum ada yang belajar sekarang" : "Nobody studying right now" }
        return isID ? "\(total) sedang belajar" : "\(total) studying now"
    }

    public func subtitle(isID: Bool) -> String {
        if total == 0 { return isID ? "Lihat kabar belajar grupmu" : "See how your groups are doing" }
        var parts: [String] = []
        if friendCount > 0 {
            parts.append(isID ? "\(friendCount) teman" : (friendCount == 1 ? "1 friend" : "\(friendCount) friends"))
        }
        if groupOnlyCount > 0 {
            parts.append(isID ? "\(groupOnlyCount) di grupmu" : "\(groupOnlyCount) in your groups")
        }
        return parts.joined(separator: " · ")
    }
}
