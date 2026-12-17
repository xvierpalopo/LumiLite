import Foundation
import Testing
@testable import LumiLiteCore

@Suite("DueDateParser")
struct DueDateParserTests {
    static var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }()

    /// Thursday 17 Dec 2026, given time (WIB).
    static func thu(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: hour, minute: minute))!
    }

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    let parser = DueDateParser(calendar: DueDateParserTests.cal)

    func parse(_ s: String, now: Date = DueDateParserTests.thu(10)) -> DueDateParseResult? {
        parser.parse(s, now: now)
    }

    // MARK: Indonesian

    @Test("besok jam 9 → Fri 09:00")
    func besokJam9() {
        #expect(parse("besok jam 9") == DueDateParseResult(date: Self.date(2026, 12, 18, 9), hasTime: true))
    }

    @Test("hari ini 21:00 → today 21:00")
    func hariIni2100() {
        #expect(parse("hari ini 21:00")?.date == Self.date(2026, 12, 17, 21))
    }

    @Test("lusa → Sat, default hour, no time")
    func lusa() {
        let r = parse("lusa")
        #expect(r?.date == Self.date(2026, 12, 19, 9))
        #expect(r?.hasTime == false)
    }

    @Test("senin depan jam 14.30 → Mon 21 Dec 14:30 (next week's Monday)")
    func seninDepan() {
        #expect(parse("senin depan jam 14.30")?.date == Self.date(2026, 12, 21, 14, 30))
    }

    @Test("jam 7 malam / besok malam / besok sore / pukul 8 pagi")
    func partsOfDay() {
        #expect(parse("jam 7 malam")?.date == Self.date(2026, 12, 17, 19))
        #expect(parse("besok malam")?.date == Self.date(2026, 12, 18, 20))
        #expect(parse("besok sore")?.date == Self.date(2026, 12, 18, 16))
        #expect(parse("besok pukul 8 pagi")?.date == Self.date(2026, 12, 18, 8))
        #expect(parse("jam 1 siang")?.date == Self.date(2026, 12, 17, 13))
    }

    @Test("Indonesian dates and relative")
    func idDatesRelative() {
        #expect(parse("6 des")?.date == Self.date(2027, 12, 6, 9)) // already passed this year
        #expect(parse("24 desember jam 10")?.date == Self.date(2026, 12, 24, 10))
        #expect(parse("2 jam lagi")?.date == Self.thu(12))
        #expect(parse("dalam 30 menit")?.date == Self.thu(10, 30))
        #expect(parse("3 hari lagi")?.date == Self.date(2026, 12, 20, 10))
        #expect(parse("jumat")?.date == Self.date(2026, 12, 18, 9))
        #expect(parse("jum'at jam 17")?.date == Self.date(2026, 12, 18, 17))
        #expect(parse("minggu depan")?.date == Self.date(2026, 12, 21, 9))
        #expect(parse("minggu")?.date == Self.date(2026, 12, 20, 9)) // Sunday, not "next week"
        #expect(parse("nanti malam")?.date == Self.date(2026, 12, 17, 20))
    }

    // MARK: English

    @Test("tomorrow 9am, fri 5pm, in 2 hours, 6 nov, explicit formats")
    func english() {
        #expect(parse("tomorrow 9am")?.date == Self.date(2026, 12, 18, 9))
        #expect(parse("fri 5pm")?.date == Self.date(2026, 12, 18, 17))
        #expect(parse("in 2 hours")?.date == Self.thu(12))
        #expect(parse("in 45 min")?.date == Self.thu(10, 45))
        #expect(parse("6 nov")?.date == Self.date(2027, 11, 6, 9))
        #expect(parse("dec 24 5:30pm")?.date == Self.date(2026, 12, 24, 17, 30))
        #expect(parse("24/12")?.date == Self.date(2026, 12, 24, 9))
        #expect(parse("24/12/2027 13:00")?.date == Self.date(2027, 12, 24, 13))
        #expect(parse("2027-01-05")?.date == Self.date(2027, 1, 5, 9))
        #expect(parse("next monday at 8")?.date == Self.date(2026, 12, 21, 8))
        #expect(parse("next week")?.date == Self.date(2026, 12, 21, 9))
        #expect(parse("noon")?.date == Self.date(2026, 12, 17, 12))
        #expect(parse("day after tomorrow 7pm")?.date == Self.date(2026, 12, 19, 19))
    }

    // MARK: Edge cases

    @Test("Time-only already passed rolls to the next day")
    func timeOnlyRollsOver() {
        #expect(parse("9am", now: Self.thu(10))?.date == Self.date(2026, 12, 18, 9))
        #expect(parse("21:00", now: Self.thu(22))?.date == Self.date(2026, 12, 18, 21))
        #expect(parse("21:00", now: Self.thu(20))?.date == Self.date(2026, 12, 17, 21))
    }

    @Test("Midnight belongs to the end of the day")
    func midnight() {
        #expect(parse("midnight", now: Self.thu(23, 30))?.date == Self.date(2026, 12, 18, 0))
        #expect(parse("tengah malam")?.date == Self.date(2026, 12, 18, 0))
        #expect(parse("jam 12 malam")?.date == Self.date(2026, 12, 18, 0))
        #expect(parse("besok tengah malam")?.date == Self.date(2026, 12, 19, 0))
        #expect(parse("12am", now: Self.thu(23, 50))?.date == Self.date(2026, 12, 18, 0))
        #expect(parse("24:00")?.date == Self.date(2026, 12, 18, 0))
    }

    @Test("Same weekday: later today keeps today, passed time goes a week ahead")
    func sameWeekday() {
        #expect(parse("thu 5pm", now: Self.thu(10))?.date == Self.date(2026, 12, 17, 17))
        #expect(parse("kamis jam 8", now: Self.thu(10))?.date == Self.date(2026, 12, 24, 8))
        #expect(parse("thursday", now: Self.thu(10))?.date == Self.date(2026, 12, 24, 9))
    }

    @Test("Tonight after 20:00 never lands in the past")
    func tonightLate() {
        let now = Self.thu(22)
        let r = parse("tonight", now: now)
        #expect(r != nil)
        #expect(r!.date > now)
    }

    @Test("Year rollover: 31 dec on 31 dec stays, 1 jan goes to next year")
    func yearRollover() {
        let now = Self.date(2026, 12, 31, 18)
        #expect(parse("1 jan", now: now)?.date == Self.date(2027, 1, 1, 9))
        #expect(parse("besok", now: now)?.date == Self.date(2027, 1, 1, 9))
    }

    @Test("Garbage and invalid dates are rejected")
    func rejects() {
        #expect(parse("") == nil)
        #expect(parse("beli susu") == nil)
        #expect(parse("besok beli susu") == nil)
        #expect(parse("31/2") == nil)
        #expect(parse("25:00") == nil)
        #expect(parse("13pm") == nil)
    }

    // MARK: Presets & chip

    @Test("Presets resolve deterministically")
    func presets() {
        let now = Self.thu(10)
        #expect(DueDatePreset.inThreeHours.resolve(now: now, calendar: Self.cal).date == Self.thu(13))
        #expect(DueDatePreset.tonight.resolve(now: now, calendar: Self.cal).date == Self.date(2026, 12, 17, 20))
        #expect(DueDatePreset.tomorrowMorning.resolve(now: now, calendar: Self.cal).date == Self.date(2026, 12, 18, 9))
        #expect(DueDatePreset.tomorrowNight.resolve(now: now, calendar: Self.cal).date == Self.date(2026, 12, 18, 20))
        #expect(DueDatePreset.friday.resolve(now: now, calendar: Self.cal).date == Self.date(2026, 12, 18, 17))
        #expect(DueDatePreset.nextWeek.resolve(now: now, calendar: Self.cal).date == Self.date(2026, 12, 21, 9))
        let late = Self.thu(21)
        #expect(DueDatePreset.tonight.resolve(now: late, calendar: Self.cal).date == Self.thu(22))
    }

    @Test("Chip labels in both languages")
    func chip() {
        let now = Self.thu(10)
        #expect(DueDateFormatter.chip(Self.date(2026, 12, 17, 21), hasTime: true, now: now, language: .en, calendar: Self.cal) == "Today 21:00")
        #expect(DueDateFormatter.chip(Self.date(2026, 12, 18, 9), hasTime: true, now: now, language: .id, calendar: Self.cal) == "Besok 09.00")
        #expect(DueDateFormatter.chip(Self.date(2026, 12, 19, 9), hasTime: false, now: now, language: .en, calendar: Self.cal) == "Sat")
        #expect(DueDateFormatter.chip(Self.date(2027, 1, 6, 9), hasTime: false, now: now, language: .en, calendar: Self.cal) == "6 Jan 2027")
    }
}
