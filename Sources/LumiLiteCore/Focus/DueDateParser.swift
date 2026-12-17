import Foundation

/// Result of parsing a typed due date such as `"besok jam 9"` or `"fri 5pm"`.
public struct DueDateParseResult: Equatable, Sendable {
    public let date: Date
    /// `false` when the user gave only a day ("besok", "6 nov"); the date then sits at the default hour.
    public let hasTime: Bool

    public init(date: Date, hasTime: Bool) {
        self.date = date
        self.hasTime = hasTime
    }
}

/// One-tap presets from Lumi's due picker: In 3 hours / Tonight / Tomorrow 9:00 / Tomorrow night / Friday / Next week.
public enum DueDatePreset: String, CaseIterable, Identifiable, Sendable {
    case inThreeHours
    case tonight
    case tomorrowMorning
    case tomorrowNight
    case friday
    case nextWeek

    public var id: String { rawValue }

    public func title(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .inThreeHours: return isID ? "3 jam lagi" : "In 3 hours"
        case .tonight: return isID ? "Nanti malam" : "Tonight"
        case .tomorrowMorning: return isID ? "Besok 09.00" : "Tomorrow 9:00"
        case .tomorrowNight: return isID ? "Besok malam" : "Tomorrow night"
        case .friday: return isID ? "Jumat" : "Friday"
        case .nextWeek: return isID ? "Minggu depan" : "Next week"
        }
    }

    public func resolve(now: Date, calendar: Calendar = .current) -> DueDateParseResult {
        let parser = DueDateParser(calendar: calendar)
        switch self {
        case .inThreeHours:
            return DueDateParseResult(date: now.addingTimeInterval(3 * 3600), hasTime: true)
        case .tonight:
            let tonight = parser.at(hour: DueDateParser.nightHour, minute: 0, on: now)
            // Already past 20:00: "tonight" means one hour from now, never a time in the past.
            if tonight <= now {
                return DueDateParseResult(date: now.addingTimeInterval(3600), hasTime: true)
            }
            return DueDateParseResult(date: tonight, hasTime: true)
        case .tomorrowMorning:
            return DueDateParseResult(date: parser.at(hour: 9, minute: 0, on: parser.addDays(1, to: now)), hasTime: true)
        case .tomorrowNight:
            return DueDateParseResult(date: parser.at(hour: DueDateParser.nightHour, minute: 0, on: parser.addDays(1, to: now)), hasTime: true)
        case .friday:
            let day = parser.nextWeekday(6, from: now, allowToday: false)
            return DueDateParseResult(date: parser.at(hour: 17, minute: 0, on: day), hasTime: true)
        case .nextWeek:
            return DueDateParseResult(date: parser.at(hour: 9, minute: 0, on: parser.nextMonday(from: now)), hasTime: true)
        }
    }
}

/// Deterministic natural-language due date parser for English and Indonesian.
///
/// Supported: today/hari ini, tomorrow/besok, lusa/day after tomorrow, tonight/nanti malam,
/// weekdays (EN + ID, short and long, `next fri`, `senin depan`), next week/minggu depan,
/// relative (`in 2 hours`, `dalam 30 menit`, `2 jam lagi`), explicit dates (`6 nov`, `nov 6`, `6/11`,
/// `2026-11-06`), times (`9am`, `5:30pm`, `17:00`, `14.30`, `jam 9`, `pukul 21`), parts of day
/// (`pagi`, `siang`, `sore`, `malam`, `morning`, `evening`, `night`), `noon`, `midnight`/`tengah malam`.
/// Any unrecognised word makes the whole input fail, so a typo never silently becomes a wrong date.
public struct DueDateParser: Sendable {
    public static let defaultHour = 9
    public static let nightHour = 20

    public let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    // MARK: Public API

    public func parse(_ raw: String, now: Date) -> DueDateParseResult? {
        var s = normalize(raw)
        guard !s.isEmpty else { return nil }

        if let relative = parseRelative(s, now: now) { return relative }

        var time: (hour: Int, minute: Int)?
        var partOfDay: PartOfDay?
        var dayOffsetForMidnight = 0

        // 1. Explicit times with am/pm.
        if let m = firstMatch(#"(?:\b(?:jam|pukul|pk|at)\s*|@\s*)?\b(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)(?=\s|$)"#, in: s) {
            guard var hour = Int(m[1]), let minute = Int(m[2].isEmpty ? "0" : m[2]),
                  (1...12).contains(hour), (0...59).contains(minute) else { return nil }
            let isPM = m[3].hasPrefix("p")
            if hour == 12 { hour = isPM ? 12 : 0 } else if isPM { hour += 12 }
            time = (hour, minute)
            s = remove(m[0], from: s)
        }

        // 2. Noon / midnight (before part-of-day so "tengah malam" is not read as "malam").
        if s.containsWord("tengah malam") || s.containsWord("midnight") {
            time = (0, 0)
            dayOffsetForMidnight = 1
            s = s.removingWord("tengah malam").removingWord("midnight")
        } else if s.containsWord("tengah hari") || s.containsWord("noon") {
            time = (12, 0)
            s = s.removingWord("tengah hari").removingWord("noon")
        }

        // 3. Part-of-day words (needed before bare "jam N" to resolve "jam 7 malam").
        var impliesToday = false
        for word in PartOfDay.lexicon where s.containsWord(word.key) {
            partOfDay = word.value
            impliesToday = PartOfDay.todayPhrases.contains(word.key)
            s = s.removingWord(word.key)
            break
        }

        // 4. "jam 9", "pukul 14.30", "at 9", "@9".
        if time == nil, let m = firstMatch(#"(?:\b(?:jam|pukul|pk|at)\s*|@\s*)(\d{1,2})(?:[:.](\d{2}))?(?=\s|$)"#, in: s) {
            guard let hour = Int(m[1]), let minute = Int(m[2].isEmpty ? "0" : m[2]),
                  (0...59).contains(minute),
                  (0...23).contains(hour) || (hour == 24 && minute == 0) else { return nil }
            time = (hour, minute)
            s = remove(m[0], from: s)
        }

        // 5. Bare 24h "17:00" / "21.30".
        if time == nil, let m = firstMatch(#"\b(\d{1,2})[:.](\d{2})(?=\s|$)"#, in: s) {
            guard let hour = Int(m[1]), let minute = Int(m[2]),
                  (0...59).contains(minute),
                  (0...23).contains(hour) || (hour == 24 && minute == 0) else { return nil }
            time = (hour, minute)
            s = remove(m[0], from: s)
        }

        // Apply part of day to a 12h-ambiguous hour ("jam 7 malam" → 19, "jam 12 malam" → midnight).
        if var t = time, let pod = partOfDay {
            switch pod {
            case .morning:
                if t.hour == 12 { t.hour = 0 }
            case .noon:
                if (1...5).contains(t.hour) { t.hour += 12 }
            case .afternoon, .evening:
                if t.hour < 12 { t.hour += 12 }
            case .night:
                if t.hour == 12 {
                    t.hour = 0
                    dayOffsetForMidnight = 1
                } else if t.hour < 12 && t.hour >= 5 {
                    t.hour += 12
                } else if t.hour < 5 {
                    // "jam 1 malam" = 01:00 after midnight.
                    dayOffsetForMidnight = 1
                }
            }
            time = t
        }
        if let t = time, t.hour == 24 {
            guard t.minute == 0 else { return nil }
            time = (0, 0)
            dayOffsetForMidnight = 1
        }

        // 6. Day part.
        var day: Date?
        var dayIsWeekdayToday = false
        var yearGiven = false

        if let resolved = parseDay(&s, now: now, hasTime: time != nil || partOfDay != nil, weekdayToday: &dayIsWeekdayToday, yearGiven: &yearGiven) {
            day = resolved
        } else if s.isInvalidMarker {
            return nil
        } else if impliesToday {
            day = calendar.startOfDay(for: now)
        }

        // Leftover must only be filler.
        let leftovers = s.split(separator: " ").map(String.init).filter { !Self.fillers.contains($0) }
        guard leftovers.isEmpty else { return nil }
        guard day != nil || time != nil || partOfDay != nil else { return nil }

        let hasTime = time != nil || partOfDay != nil
        let hm = time ?? (partOfDay.map { ($0.defaultHour, 0) } ?? (Self.defaultHour, 0))

        if let baseDay = day {
            var result = at(hour: hm.0, minute: hm.1, on: addDays(dayOffsetForMidnight, to: baseDay))
            // "fri 5pm" said on a Friday after 17:00 → next Friday.
            if dayIsWeekdayToday && result <= now {
                result = addDays(7, to: result)
            }
            // "tonight" typed after 20:00 without a time: an hour from now, never the past.
            if impliesToday && time == nil && result <= now {
                result = now.addingTimeInterval(3600)
            }
            return DueDateParseResult(date: result, hasTime: hasTime)
        }

        // Time only: today, or tomorrow when that moment already passed (midnight edge included).
        var result = at(hour: hm.0, minute: hm.1, on: addDays(dayOffsetForMidnight, to: now))
        if result <= now {
            result = addDays(1, to: result)
        }
        return DueDateParseResult(date: result, hasTime: hasTime)
    }

    // MARK: Day parsing

    private func parseDay(
        _ s: inout String,
        now: Date,
        hasTime: Bool,
        weekdayToday: inout Bool,
        yearGiven: inout Bool
    ) -> Date? {
        let startOfToday = calendar.startOfDay(for: now)

        // Phrases first ("minggu depan" must not read as Sunday).
        let phrases: [(String, () -> Date)] = [
            ("day after tomorrow", { addDays(2, to: startOfToday) }),
            ("lusa", { addDays(2, to: startOfToday) }),
            ("next week", { nextMonday(from: now) }),
            ("minggu depan", { nextMonday(from: now) }),
            ("pekan depan", { nextMonday(from: now) }),
            ("hari ini", { startOfToday }),
            ("today", { startOfToday }),
            ("tonight", { startOfToday }),
            ("nanti", { startOfToday }),
            ("tomorrow", { addDays(1, to: startOfToday) }),
            ("tomorow", { addDays(1, to: startOfToday) }),
            ("tmrw", { addDays(1, to: startOfToday) }),
            ("tmr", { addDays(1, to: startOfToday) }),
            ("besok", { addDays(1, to: startOfToday) }),
            ("besuk", { addDays(1, to: startOfToday) }),
            ("bsk", { addDays(1, to: startOfToday) }),
        ]
        for (phrase, resolve) in phrases where s.containsWord(phrase) {
            s = s.removingWord(phrase)
            return resolve()
        }

        // ISO yyyy-mm-dd.
        if let m = firstMatch(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#, in: s) {
            s = remove(m[0], from: s)
            yearGiven = true
            return makeDate(year: Int(m[1]), month: Int(m[2]), day: Int(m[3]), now: now, yearGiven: true) ?? invalid(&s)
        }

        // d/m[/y] (Indonesian & UK order).
        if let m = firstMatch(#"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#, in: s) {
            s = remove(m[0], from: s)
            var year: Int? = m[3].isEmpty ? nil : Int(m[3])
            if let y = year, y < 100 { year = 2000 + y }
            yearGiven = year != nil
            return makeDate(year: year, month: Int(m[2]), day: Int(m[1]), now: now, yearGiven: yearGiven) ?? invalid(&s)
        }

        // "6 nov [2026]" / "nov 6[, 2026]".
        let monthAlternation = Self.monthNames.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        if let m = firstMatch(#"\b(\d{1,2})\s+("# + monthAlternation + #")\b(?:\s+(\d{4}))?"#, in: s) {
            s = remove(m[0], from: s)
            yearGiven = !m[3].isEmpty
            return makeDate(year: Int(m[3]), month: Self.monthNames[m[2]], day: Int(m[1]), now: now, yearGiven: yearGiven) ?? invalid(&s)
        }
        if let m = firstMatch(#"\b("# + monthAlternation + #")\s+(\d{1,2})\b(?:,?\s+(\d{4}))?"#, in: s) {
            s = remove(m[0], from: s)
            yearGiven = !m[3].isEmpty
            return makeDate(year: Int(m[3]), month: Self.monthNames[m[1]], day: Int(m[2]), now: now, yearGiven: yearGiven) ?? invalid(&s)
        }

        // Weekdays, optionally "next X" / "X depan" / "this X" / "X ini".
        for (name, weekday) in Self.weekdayNames.sorted(by: { $0.key.count > $1.key.count }) where s.containsWord(name) {
            var isNext = false
            if s.containsWord("next \(name)") {
                isNext = true
                s = s.removingWord("next \(name)")
            } else if s.containsWord("\(name) depan") {
                isNext = true
                s = s.removingWord("\(name) depan")
            } else if s.containsWord("this \(name)") {
                s = s.removingWord("this \(name)")
            } else if s.containsWord("\(name) ini") {
                s = s.removingWord("\(name) ini")
            } else {
                s = s.removingWord(name)
            }
            let todayWeekday = calendar.component(.weekday, from: now)
            if !isNext && todayWeekday == weekday && hasTime {
                // Same weekday with a time: today, rolled a week later by the caller if that time passed.
                weekdayToday = true
                return startOfToday
            }
            var target = nextWeekday(weekday, from: now, allowToday: false)
            if isNext, isSameWeek(target, now) {
                target = addDays(7, to: target)
            }
            return target
        }
        return nil
    }

    private func invalid(_ s: inout String) -> Date? {
        s = String.invalidMarker
        return nil
    }

    // MARK: Relative

    private func parseRelative(_ s: String, now: Date) -> DueDateParseResult? {
        let unit = #"(minutes|minute|mins|min|menit|m|hours|hour|hrs|hr|h|jam|days|day|d|hari|weeks|week|w|minggu|pekan)"#
        let patterns = [
            #"^(?:in|dalam)\s+(\d{1,4})\s*"# + unit + #"$"#,
            #"^(\d{1,4})\s*"# + unit + #"\s+(?:lagi|from now)$"#,
        ]
        for pattern in patterns {
            guard let m = firstMatch(pattern, in: s), let amount = Int(m[1]), amount > 0 else { continue }
            let seconds: TimeInterval
            switch m[2] {
            case "minutes", "minute", "mins", "min", "menit", "m": seconds = 60
            case "hours", "hour", "hrs", "hr", "h", "jam": seconds = 3600
            case "days", "day", "d", "hari":
                return DueDateParseResult(date: addDays(amount, to: now), hasTime: true)
            default:
                return DueDateParseResult(date: addDays(amount * 7, to: now), hasTime: true)
            }
            return DueDateParseResult(date: now.addingTimeInterval(Double(amount) * seconds), hasTime: true)
        }
        return nil
    }

    // MARK: Calendar helpers (internal so presets can reuse)

    func addDays(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(Double(days) * 86_400)
    }

    func at(hour: Int, minute: Int, on day: Date) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }

    /// Next date with `weekday` (1 = Sunday … 7 = Saturday) strictly after today unless `allowToday`.
    func nextWeekday(_ weekday: Int, from now: Date, allowToday: Bool) -> Date {
        let start = calendar.startOfDay(for: now)
        let today = calendar.component(.weekday, from: now)
        var delta = (weekday - today + 7) % 7
        if delta == 0 && !allowToday { delta = 7 }
        return addDays(delta, to: start)
    }

    /// Monday of the following week (ISO week starts Monday).
    func nextMonday(from now: Date) -> Date {
        nextWeekday(2, from: now, allowToday: false)
    }

    private func isSameWeek(_ a: Date, _ b: Date) -> Bool {
        var iso = calendar
        iso.firstWeekday = 2
        return iso.isDate(a, equalTo: b, toGranularity: .weekOfYear)
    }

    private func makeDate(year: Int?, month: Int?, day: Int?, now: Date, yearGiven: Bool) -> Date? {
        guard let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
        if yearGiven {
            let comps = DateComponents(year: year, month: month, day: day)
            guard let date = calendar.date(from: comps),
                  calendar.component(.month, from: date) == month,
                  calendar.component(.day, from: date) == day else { return nil }
            return date
        }

        let currentYear = calendar.component(.year, from: now)
        let todayStart = calendar.startOfDay(for: now)
        // Search up to 8 years ahead so Feb 29 lands on the next valid leap year (including century boundaries).
        for offset in 0...8 {
            let comps = DateComponents(year: currentYear + offset, month: month, day: day)
            guard let date = calendar.date(from: comps),
                  calendar.component(.month, from: date) == month,
                  calendar.component(.day, from: date) == day else { continue }
            if date >= todayStart {
                return date
            }
        }
        return nil
    }

    // MARK: Text helpers

    private func normalize(_ raw: String) -> String {
        var s = raw.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "jum'at", with: "jumat")
            .replacingOccurrences(of: ",", with: " ")
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func firstMatch(_ pattern: String, in s: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<match.numberOfRanges).map { i in
            guard let r = Range(match.range(at: i), in: s) else { return "" }
            return String(s[r])
        }
    }

    private func remove(_ fragment: String, from s: String) -> String {
        guard let r = s.range(of: fragment) else { return s }
        var out = s
        out.replaceSubrange(r, with: " ")
        return out.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: Lexicon

    static let fillers: Set<String> = ["at", "on", "by", "due", "the", "pada", "tgl", "tanggal", "hari", "jam", "pukul", "@", "-", "this", "ini"]

    static let weekdayNames: [String: Int] = [
        "sunday": 1, "sun": 1, "minggu": 1, "ahad": 1, "min": 1,
        "monday": 2, "mon": 2, "senin": 2, "sen": 2,
        "tuesday": 3, "tue": 3, "tues": 3, "selasa": 3, "sel": 3,
        "wednesday": 4, "wed": 4, "rabu": 4, "rab": 4,
        "thursday": 5, "thu": 5, "thur": 5, "thurs": 5, "kamis": 5, "kam": 5,
        "friday": 6, "fri": 6, "jumat": 6, "jum": 6,
        "saturday": 7, "sat": 7, "sabtu": 7, "sab": 7,
    ]

    static let monthNames: [String: Int] = [
        "january": 1, "januari": 1, "jan": 1,
        "february": 2, "februari": 2, "feb": 2, "peb": 2,
        "march": 3, "maret": 3, "mar": 3,
        "april": 4, "apr": 4,
        "may": 5, "mei": 5,
        "june": 6, "juni": 6, "jun": 6,
        "july": 7, "juli": 7, "jul": 7,
        "august": 8, "agustus": 8, "aug": 8, "agu": 8, "agt": 8, "ags": 8,
        "september": 9, "sept": 9, "sep": 9,
        "october": 10, "oktober": 10, "oct": 10, "okt": 10,
        "november": 11, "nopember": 11, "nov": 11, "nop": 11,
        "december": 12, "desember": 12, "dec": 12, "des": 12,
    ]
}

enum PartOfDay: Sendable {
    case morning, noon, afternoon, evening, night

    var defaultHour: Int {
        switch self {
        case .morning: return 9
        case .noon: return 12
        case .afternoon: return 16
        case .evening: return 19
        case .night: return DueDateParser.nightHour
        }
    }

    static let todayPhrases: Set<String> = ["malam ini", "nanti malam", "tonight"]

    /// Ordered: multi-word and longer keys first.
    static let lexicon: [(key: String, value: PartOfDay)] = [
        ("malam ini", .night),
        ("nanti malam", .night),
        ("tonight", .night),
        ("morning", .morning),
        ("pagi", .morning),
        ("afternoon", .afternoon),
        ("sore", .afternoon),
        ("evening", .evening),
        ("night", .night),
        ("malam", .night),
        ("siang", .noon),
    ]
}

private extension String {
    static let invalidMarker = "\u{0}invalid"
    var isInvalidMarker: Bool { self == Self.invalidMarker }

    func containsWord(_ word: String) -> Bool {
        range(of: "(^|\\s)" + NSRegularExpression.escapedPattern(for: word) + "($|\\s)", options: .regularExpression) != nil
    }

    func removingWord(_ word: String) -> String {
        replacingOccurrences(of: "(^|\\s)" + NSRegularExpression.escapedPattern(for: word) + "($|\\s)", with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Chip formatting

public enum DueDateFormatter {
    /// Short label for the preview chip / task row: "Today 21:00", "Besok 09.00", "Fri 17:00", "6 Nov".
    public static func chip(_ date: Date, hasTime: Bool, now: Date, language: AppLanguage, calendar: Calendar = .current) -> String {
        let isID = language == .id
        let locale = Locale(identifier: isID ? "id_ID" : "en_GB")
        let timeFormatter = DateFormatter()
        timeFormatter.locale = locale
        timeFormatter.calendar = calendar
        timeFormatter.timeZone = calendar.timeZone
        timeFormatter.dateFormat = isID ? "HH.mm" : "HH:mm"
        let time = hasTime ? " " + timeFormatter.string(from: date) : ""

        let startNow = calendar.startOfDay(for: now)
        let startDate = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: startNow, to: startDate).day ?? 0
        switch days {
        case 0: return (isID ? "Hari ini" : "Today") + time
        case 1: return (isID ? "Besok" : "Tomorrow") + time
        case -1: return (isID ? "Kemarin" : "Yesterday") + time
        case 2...6:
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = "EEE"
            return f.string(from: date) + time
        default:
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy"
            return f.string(from: date) + time
        }
    }

    public static func isOverdue(_ date: Date, now: Date) -> Bool { date < now }
}
