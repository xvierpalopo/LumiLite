import Foundation
import Testing
@testable import LumiLiteCore

private func freshDefaults() -> UserDefaults {
    let name = "test.agenda.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Jakarta")!
    return c
}()

private func at(_ d: Int, _ h: Int, _ m: Int = 0, month: Int = 12) -> Date {
    cal.date(from: DateComponents(year: 2026, month: month, day: d, hour: h, minute: m))!
}

/// Thu 17 Dec 2026 = weekday 5.
private func classOn(_ weekday: Int, _ sh: Int, _ eh: Int, _ name: String = "PBO") -> ClassSession {
    ClassSession(id: "c\(weekday)\(sh)", campus: .ui, courseName: name, weekday: weekday,
                 startHour: sh, startMinute: 0, endHour: eh, endMinute: 0, location: "R1")
}

@Suite("Calendar & Today aggregation")
struct AgendaTests {
    let agg = CalendarAggregator(calendar: cal)

    @Test("Events per day merge classes, slots, LMS, deadlines, todos and accepted plan")
    func eventsOnDay() {
        let todo = TodoItem(title: "Bayar UKT", dueDate: at(17, 15))
        let sources = AgendaSources(
            classes: [classOn(5, 8, 10), classOn(6, 8, 10)],
            slots: [RecurringSlot(title: "Gym", weekday: 5, startMinutes: 18 * 60, endMinutes: 19 * 60)],
            lmsDeadlines: [AcademicDeadline(id: "1", campus: .ui, courseName: "SDA", title: "Tugas 3", dueDate: at(17, 23, 59)),
                           AcademicDeadline(id: "2", campus: .ui, title: "UTS Kalkulus", dueDate: at(17, 13))],
            localDeadlines: [LocalDeadline(title: "Laprak", dueDate: at(17, 12))],
            todos: [todo, TodoItem(title: "Later", dueDate: at(18, 9))],
            acceptedBlocks: [StudyBlock(itemID: "x", title: "Study", start: at(17, 16), end: at(17, 17))]
        )
        let events = agg.events(on: at(17, 0), sources: sources)
        #expect(events.map(\.kind) == [.classSession, .deadline, .exam, .todo, .studyPlan, .slot, .lmsDue])
        #expect(events.first { $0.kind == .todo }?.todoID == todo.id)
        #expect(agg.events(on: at(17, 0), sources: sources, hidden: [.classSession, .slot]).count == 5)
        #expect(agg.kinds(on: at(18, 0), sources: sources) == [.classSession, .todo])
        #expect(Set(agg.kindsInMonth(of: at(1, 0), sources: sources)) == Set(CalendarEventKind.allCases))
    }

    @Test("Month grid is Monday-first 6×7 and week is Monday–Sunday")
    func grids() {
        let grid = agg.monthGrid(for: at(17, 0))
        #expect(grid.count == 6 && grid.allSatisfy { $0.count == 7 })
        #expect(cal.component(.day, from: grid[0][0]) == 30) // Mon 30 Nov
        #expect(cal.component(.weekday, from: grid[0][0]) == 2)
        let week = agg.weekDays(containing: at(17, 10))
        #expect(cal.component(.day, from: week.first!) == 14)
        #expect(cal.component(.day, from: week.last!) == 20)
        #expect(cal.component(.month, from: agg.shift(at(17, 0), mode: .month, by: 1)) == 1)
        #expect(cal.component(.day, from: agg.shift(at(17, 0), mode: .week, by: -1)) == 10)
    }

    @Test("Hide earlier splits only today's past events")
    func splitEarlier() {
        let sources = AgendaSources(classes: [classOn(5, 8, 10), classOn(5, 13, 15)])
        let events = agg.events(on: at(17, 0), sources: sources)
        let split = agg.splitEarlier(events, day: at(17, 0), now: at(17, 11))
        #expect(split.earlier.count == 1 && split.upcoming.count == 1)
        #expect(agg.splitEarlier(events, day: at(16, 0), now: at(17, 11)).earlier.count == 2)
        #expect(agg.splitEarlier(events, day: at(18, 0), now: at(17, 11)).upcoming.count == 2)
    }

    @Test("Study planner avoids classes, respects skip and reports shortfall")
    func planner() {
        let planner = StudyPlanner(calendar: cal)
        let now = at(17, 10)
        // Due Fri 18 Dec 11:00; Thu 13–22 has class 13–15 → blocks at 10:00? no: start rounds up to 10:00.
        let sources = AgendaSources(
            classes: [classOn(5, 10, 12)],
            localDeadlines: [LocalDeadline(title: "Essay", dueDate: at(18, 11))]
        )
        let plan = planner.plan(sources: sources, now: now, skippedKeys: [])
        #expect(plan.proposals.count == 2)
        #expect(plan.proposals[0].start == at(17, 12))
        #expect(plan.proposals[1].start == at(17, 13))
        #expect(plan.dueThisWeek.first?.shortMinutes == 0)

        let skipped = planner.plan(sources: sources, now: now, skippedKeys: [plan.proposals[0].key])
        #expect(skipped.proposals[0].start == at(17, 12, 30))

        // Due in 1 hour, inside a class → not enough free time.
        let tight = AgendaSources(classes: [classOn(5, 10, 12)], localDeadlines: [LocalDeadline(title: "Quiz prep", dueDate: at(17, 11))])
        let tightPlan = planner.plan(sources: tight, now: now, skippedKeys: [])
        #expect(tightPlan.proposals.isEmpty)
        #expect(tightPlan.totalShortMinutes == 120)

        // Accepted past block counts as studied.
        let accepted = StudyBlock(itemID: "dl:\(sources.localDeadlines[0].id)", title: "Essay", start: at(17, 8), end: at(17, 9))
        var withAccepted = sources
        withAccepted.acceptedBlocks = [accepted]
        let p2 = planner.plan(sources: withAccepted, now: now, skippedKeys: [])
        #expect(p2.dueThisWeek[0].doneMinutes == 60)
        #expect(p2.proposals.count == 1)
    }

    @Test("Calendar preferences persist slots, styles, hidden kinds and plan decisions")
    @MainActor
    func preferences() {
        let d = freshDefaults()
        let prefs = CalendarPreferencesStore(userDefaults: d)
        let slot = prefs.addSlot(title: "Asdos", weekday: 2, startMinutes: 600, endMinutes: 660)!
        #expect(prefs.addSlot(title: "Bad", weekday: 2, startMinutes: 600, endMinutes: 600) == nil)
        prefs.setColor("#ffffff", for: .todo)
        prefs.setShape(.square, for: .todo)
        prefs.toggleHidden(.classSession)
        prefs.viewMode = .week
        let block = StudyBlock(itemID: "a", title: "A", start: at(17, 12), end: at(17, 13))
        prefs.accept(block)
        prefs.accept(block)

        let r = CalendarPreferencesStore(userDefaults: d)
        #expect(r.slots.map(\.id) == [slot])
        #expect(r.style(for: .todo) == CalendarKindStyle(colorHex: "#ffffff", shape: .square))
        #expect(r.hiddenKinds == [.classSession])
        #expect(r.viewMode == .week)
        #expect(r.acceptedBlocks.count == 1)

        r.resetStyle(for: .todo)
        #expect(r.style(for: .todo).colorHex == CalendarEventKind.todo.defaultColorHex)
        r.removeFromPlan(block)
        #expect(r.acceptedBlocks.isEmpty)
        #expect(r.skippedBlockKeys.contains(block.key))
        r.removeSlot(id: slot)
        #expect(r.slots.isEmpty)
    }

    @Test("Today agenda: schedule, due soon, exams, todo ordering, evening lines")
    func today() {
        let builder = TodayAgendaBuilder(calendar: cal)
        let now = at(17, 11)
        let overdueTodo = TodoItem(title: "Overdue", dueDate: at(16, 9))
        let undated = TodoItem(title: "Undated")
        let later = TodoItem(title: "Later", dueDate: at(20, 9))
        let sources = AgendaSources(
            classes: [classOn(5, 8, 10), classOn(5, 13, 15)],
            lmsDeadlines: [
                AcademicDeadline(id: "a", campus: .ui, title: "Tugas 1", dueDate: at(17, 23), submissionStatus: .draft),
                AcademicDeadline(id: "b", campus: .ui, title: "Tugas 2", dueDate: at(18, 9), submissionStatus: .submitted),
                AcademicDeadline(id: "c", campus: .ui, title: "UAS Fisika", dueDate: at(22, 8)),
                AcademicDeadline(id: "d", campus: .ui, title: "Far", dueDate: at(28, 8)),
            ],
            localDeadlines: [LocalDeadline(title: "Late", dueDate: at(17, 9))],
            todos: [later, undated, overdueTodo, TodoItem(title: "Done", isDone: true)]
        )
        let suggestion = StudyBlock(itemID: "x", title: "Study Tugas 1", start: at(17, 16), end: at(17, 17))
        let agenda = builder.build(sources: sources, now: now, suggestions: [suggestion], sunset: at(17, 17, 50))
        #expect(agenda.schedule.map(\.title) == ["PBO", "Study Tugas 1"])
        #expect(agenda.schedule.last?.isSuggestion == true)
        #expect(agenda.dueSoon.map(\.title) == ["Late", "Tugas 1", "Tugas 2"])
        #expect(agenda.dueSoon.map(\.status) == [.overdue, .draft, .submitted])
        #expect(agenda.exams.map(\.title) == ["UAS Fisika"])
        #expect(agenda.todos.map(\.title) == ["Overdue", "Undated", "Later"])
        #expect(agenda.todoTotal == 3)
        #expect(agenda.daylightHoursLeft == nil) // schedule not empty
        #expect(!agenda.isEmpty)

        let evening = builder.build(sources: AgendaSources(), now: at(17, 15), sunset: at(17, 17, 50))
        #expect(evening.isEmpty)
        #expect(evening.daylightHoursLeft == 2)
        #expect(!evening.nothingTomorrow)
        let night = builder.build(sources: AgendaSources(), now: at(17, 19), campusReady: false)
        #expect(night.nothingTomorrow)
        #expect(night.needsCampusSetup)
    }
}

// MARK: - Prompter

@MainActor
final class FakeFrameDriver: PrompterFrameDriver {
    private(set) var isRunning = false
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var handler: (@MainActor (TimeInterval) -> Void)?

    func start(_ onFrame: @escaping @MainActor (TimeInterval) -> Void) {
        isRunning = true
        startCount += 1
        handler = onFrame
    }

    func stop() {
        isRunning = false
        stopCount += 1
        handler = nil
    }

    func fire(_ t: TimeInterval) { handler?(t) }
}

@Suite("PrompterController")
@MainActor
struct PrompterTests {
    func make() -> (PrompterController, FakeFrameDriver) {
        let c = PrompterController(userDefaults: freshDefaults())
        c.script = "one two three\nfour five"
        c.updateGeometry(contentHeight: 1000, viewportHeight: 200)
        let driver = FakeFrameDriver()
        c.frameDriver = driver
        return (c, driver)
    }

    @Test("Loop runs only while playing and visible")
    func driverLifecycle() {
        let (c, driver) = make()
        #expect(c.wordCount == 5)
        c.play()
        #expect(c.state == .playing)
        #expect(!driver.isRunning) // not visible yet
        c.setVisible(true)
        #expect(driver.isRunning)

        c.pause()
        #expect(!driver.isRunning)
        #expect(c.state == .paused)
        c.togglePlay()
        #expect(driver.isRunning)

        c.setVisible(false) // closing the page/panel pauses and stops the loop
        #expect(!driver.isRunning)
        #expect(c.state == .paused)
        #expect(driver.startCount == 2)
    }

    @Test("Frames advance by elapsed time; finishing stops the loop")
    func advanceAndFinish() {
        let (c, driver) = make()
        c.setVisible(true)
        c.play()
        let pps = c.pointsPerSecond
        driver.fire(0)       // first frame only primes the clock
        driver.fire(1.0 / 120) // one ProMotion frame
        #expect(abs(c.offset - pps / 120) < 0.0001)
        driver.fire(10)      // a stall is clamped to 0.1 s, never a jump
        #expect(abs(c.offset - pps * (1.0 / 120 + 0.1)) < 0.0001)

        c.advance(by: 10_000)
        #expect(c.state == .finished)
        #expect(c.offset == c.maxOffset)
        #expect(!driver.isRunning)

        c.play() // replay from the top
        #expect(c.offset == 0)
        #expect(driver.isRunning)
        c.reset()
        #expect(c.state == .idle && c.offset == 0 && !driver.isRunning)
    }

    @Test("Live speed/size/mirror controls are clamped and persisted")
    func controls() {
        let d = freshDefaults()
        let c = PrompterController(userDefaults: d)
        c.script = "hello"
        for _ in 0..<20 { c.faster() }
        #expect(c.speed == 10)
        for _ in 0..<20 { c.slower() }
        #expect(c.speed == 1)
        c.setSpeed(4)
        for _ in 0..<20 { c.largerText() }
        #expect(c.fontSize == PrompterController.fontRange.upperBound)
        c.toggleMirror()

        let r = PrompterController(userDefaults: d)
        #expect(r.script == "hello")
        #expect(r.speed == 4)
        #expect(r.fontSize == PrompterController.fontRange.upperBound)
        #expect(r.isMirrored)
    }

    @Test("Edit mode, empty script and replacing the driver never leak a running loop")
    func guards() {
        let (c, driver) = make()
        c.setVisible(true)
        c.play()
        c.isEditing = true
        #expect(c.state == .paused && !driver.isRunning)

        c.play()
        let other = FakeFrameDriver()
        c.frameDriver = other // old driver must be stopped
        #expect(!driver.isRunning)
        #expect(other.isRunning)
        c.frameDriver = nil
        #expect(!other.isRunning)

        let empty = PrompterController(userDefaults: freshDefaults())
        empty.script = "   "
        empty.play()
        #expect(empty.state == .idle)
    }
}
