import Foundation
import Testing
@testable import LumiLiteCore

private func makeUTCDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    return cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func makeUTCCalendar() -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    return cal
}

private func makeFreshDefaults(_ prefix: String) -> UserDefaults {
    let suite = "lumilite.audit.\(prefix).\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

@MainActor
private final class AuditPrompterDriver: PrompterFrameDriver {
    private(set) var isRunning = false
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start(_ onFrame: @escaping @MainActor (TimeInterval) -> Void) {
        isRunning = true
        startCount += 1
    }

    func stop() {
        isRunning = false
        stopCount += 1
    }
}

@Suite("Track 2B Audit: Prompter, Pomodoro, Study Tracker, To-Do, Calendar & Weather")
@MainActor
struct ProductivityAndWeatherAuditTests {

    // MARK: - C3-02: Prompter Visibility Ref-Count

    @Test("PrompterController keeps playback running across overlapping inline and fullscreen visibility")
    func prompterRefCountVisibility() {
        let controller = PrompterController(userDefaults: makeFreshDefaults("prompter"))
        let driver = AuditPrompterDriver()
        controller.script = "Hello world from Lumi teleprompter"
        controller.updateGeometry(contentHeight: 800, viewportHeight: 200)
        controller.frameDriver = driver

        controller.beginVisible()
        #expect(controller.visibleCount == 1)
        #expect(controller.isVisible)

        controller.play()
        #expect(controller.state == .playing)
        #expect(driver.isRunning)

        // Fullscreen surface appears before inline surface disappears.
        controller.beginVisible()
        #expect(controller.visibleCount == 2)
        controller.endVisible()
        #expect(controller.visibleCount == 1)
        #expect(controller.isVisible)
        #expect(controller.state == .playing)
        #expect(driver.isRunning)

        // Final disappear stops driver and pauses playback.
        controller.endVisible()
        #expect(controller.visibleCount == 0)
        #expect(!controller.isVisible)
        #expect(controller.state == .paused)
        #expect(!driver.isRunning)

        // Extra endVisible is clamped at 0.
        controller.endVisible()
        #expect(controller.visibleCount == 0)
    }

    // MARK: - C3-06: Pomodoro, Stopwatch, Study Tracker

    @Test("Skipped Pomodoro focus phase is not counted as completed")
    func skippedPomodoroFocusNotCounted() {
        let config = PomodoroConfig(
            focusDuration: 1500,
            shortBreakDuration: 300,
            longBreakDuration: 900,
            cyclesBeforeLongBreak: 4,
            soundEnabled: false
        )
        let timer = PomodoroTimer(config: config)
        timer.startFocusCycle()
        #expect(timer.phase == .focus)
        #expect(timer.completedFocusSessions == 0)

        timer.skipPhase()
        #expect(timer.phase == .shortBreak)
        #expect(timer.completedFocusSessions == 0)
        timer.stopSession()
    }

    @Test("Stopwatch 4h auto-stop accumulates across segments and caps overshoot")
    func stopwatchAutoStopAcrossSegments() {
        let sw = StopwatchEngine()
        var autoStopCount = 0
        sw.onAutoStopped = { autoStopCount += 1 }

        let t0 = makeUTCDate(2026, 12, 17, 10, 0)
        sw.start(now: t0)
        // Run 3 hours then pause.
        sw.stop(now: t0.addingTimeInterval(3 * 3600))
        #expect(sw.baseSeconds == 3 * 3600)
        #expect(autoStopCount == 0)

        // Resume and advance 2 hours (total 5h -> should auto-stop at 4h cap).
        let t1 = t0.addingTimeInterval(3.5 * 3600)
        sw.start(now: t1)
        sw.checkAutoStop(now: t1.addingTimeInterval(2 * 3600))
        #expect(!sw.isRunning)
        #expect(autoStopCount == 1)
        #expect(sw.baseSeconds == 4 * 3600)
        #expect(!sw.hasActiveTimer)

        // Restarting after auto-stop allows another 4h block instead of stopping immediately.
        let t2 = t1.addingTimeInterval(2.5 * 3600)
        sw.start(now: t2)
        sw.checkAutoStop(now: t2.addingTimeInterval(3600))
        #expect(sw.isRunning)
        #expect(autoStopCount == 1)
        sw.reset()
    }

    @Test("LocalStudyTrackerStore reconciles ghost activeSession on reload and splits cross-midnight sessions")
    func studyTrackerReconcileAndCrossMidnight() {
        let cal = makeUTCCalendar()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-audit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Cross-midnight split: 23:40 Day 1 -> 00:20 Day 2 (40 minutes: 20m Day 1 + 20m Day 2).
        let store = LocalStudyTrackerStore(directoryURL: tempDir, calendar: cal)
        let start = makeUTCDate(2026, 12, 17, 23, 40)
        let end = makeUTCDate(2026, 12, 18, 0, 20)
        store.startSession(mode: .pomodoro, label: "Algo", subject: "Algo", now: start)
        let record = store.finishSession(now: end)
        #expect(record?.minutes == 40)
        #expect(store.daysByKey["2026-12-17"]?.minutes == 20)
        #expect(store.daysByKey["2026-12-18"]?.minutes == 20)

        // 2. Simulate an ungraceful quit leaving an activeSession on disk.
        store.startSession(mode: .stopwatch, label: "Ghost", subject: "OS", now: makeUTCDate(2026, 12, 18, 10, 0))
        #expect(store.activeSession != nil)

        // Reloading from disk reconciles and clears the ghost activeSession.
        let reloaded = LocalStudyTrackerStore(directoryURL: tempDir, calendar: cal)
        #expect(reloaded.activeSession == nil)
    }

    @Test("TodoStore stops active task-bound countdown when completed or deleted")
    func todoStopsActiveCountdown() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-todo-cd-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let todos = TodoStore(userDefaults: makeFreshDefaults("todo-cd"))
        let tracker = LocalStudyTrackerStore(directoryURL: tempDir)
        let coordinator = FocusSessionCoordinator(pomodoro: PomodoroTimer(), tracker: tracker)

        let id1 = todos.add(title: "Finish report")!
        let item1 = todos.item(id: id1)!
        #expect(coordinator.startWorking(on: item1, todos: todos, focusSeconds: 600))
        #expect(coordinator.countdown.isActive)

        todos.toggle(id: id1)
        #expect(!coordinator.countdown.isActive)

        let id2 = todos.add(title: "Submit lab")!
        let item2 = todos.item(id: id2)!
        #expect(coordinator.startWorking(on: item2, todos: todos, focusSeconds: 600))
        #expect(coordinator.countdown.isActive)

        todos.remove(id: id2)
        #expect(!coordinator.countdown.isActive)
    }

    // MARK: - C3-07: DueDateParser & CalendarAgenda Deduplication

    @Test("DueDateParser handles curly apostrophe Jum’at, leap years, and rejects invalid hour 24:30")
    func dueDateParserAuditCases() {
        let cal = makeUTCCalendar()
        let parser = DueDateParser(calendar: cal)
        let nonLeapNow = makeUTCDate(2026, 6, 1, 10, 0)

        // Curly apostrophe "Jum’at"
        let jumat = parser.parse("Jum’at jam 15:00", now: nonLeapNow)
        #expect(jumat != nil)
        if let d = jumat?.date {
            #expect(cal.component(.weekday, from: d) == 6) // Friday
            #expect(cal.component(.hour, from: d) == 15)
        }

        // Leap year: "29 feb" without year resolves to next leap year (2028-02-29), not nil or March 1.
        let feb29Next = parser.parse("29 feb", now: nonLeapNow)
        #expect(feb29Next != nil)
        if let d = feb29Next?.date {
            #expect(cal.component(.year, from: d) == 2028)
            #expect(cal.component(.month, from: d) == 2)
            #expect(cal.component(.day, from: d) == 29)
        }

        // Explicit non-leap year 29 Feb must be rejected; explicit leap year 2028 must succeed.
        #expect(parser.parse("29 feb 2026", now: nonLeapNow) == nil)
        #expect(parser.parse("2026-02-29", now: nonLeapNow) == nil)
        let feb29Explicit = parser.parse("29 feb 2028", now: nonLeapNow)
        #expect(feb29Explicit != nil)
        if let d = feb29Explicit?.date {
            #expect(cal.component(.year, from: d) == 2028)
            #expect(cal.component(.month, from: d) == 2)
            #expect(cal.component(.day, from: d) == 29)
        }

        // Invalid time 24:30 rejected; 24:00 accepted as midnight next day.
        #expect(parser.parse("besok 24:30", now: nonLeapNow) == nil)
        #expect(parser.parse("jam 24:30", now: nonLeapNow) == nil)
        #expect(parser.parse("besok 24:00", now: nonLeapNow) != nil)
    }

    @Test("CalendarAggregator and StudyPlanner deduplicate LMS auto-imported To-dos")
    func calendarDeduplicatesAutoImportedLMS() {
        let cal = makeUTCCalendar()
        let now = makeUTCDate(2026, 12, 14, 9, 0) // Monday
        let due = makeUTCDate(2026, 12, 16, 23, 59) // Wednesday

        let lmsDeadline = AcademicDeadline(
            id: "assign-42",
            campus: .ui,
            courseCode: "CS101",
            courseName: "Algorithms",
            title: "Problem Set 3",
            dueDate: due,
            submissionStatus: .notSubmitted
        )
        let autoTodo = TodoItem(
            title: "Problem Set 3",
            notes: "Algorithms",
            dueDate: due,
            dueHasTime: true,
            sourceID: "ui:assign-42"
        )
        let manualTodo = TodoItem(
            title: "Buy notebook",
            dueDate: due,
            dueHasTime: true,
            sourceID: nil
        )

        let sources = AgendaSources(
            lmsDeadlines: [lmsDeadline],
            todos: [autoTodo, manualTodo]
        )

        let agg = CalendarAggregator(calendar: cal)
        let dayEvents = agg.events(on: due, sources: sources)
        #expect(dayEvents.count == 2)
        #expect(dayEvents.filter { $0.title == "Problem Set 3" }.count == 1)
        #expect(dayEvents.contains { $0.kind == .todo && $0.title == "Buy notebook" })

        let planner = StudyPlanner(calendar: cal)
        let dueItems = planner.dueThisWeek(sources: sources, now: now)
        #expect(dueItems.count == 2)
        #expect(dueItems.filter { $0.title == "Problem Set 3" }.count == 1)
    }

    // MARK: - C3-08: LocationProvider, WeatherMonitor, BMKGClient, RainEnsembleEngine

    @Test("LocationProvider coalesces concurrent callers without overwriting continuations")
    func locationProviderConcurrentCoalescing() async {
        let provider = LocationProvider()
        let expected = WeatherLocation(latitude: -6.36, longitude: 106.82, label: "Depok", isDefaultFallback: false)

        async let r1 = provider._testEnqueueRequest(timeoutNanoseconds: 2_000_000_000)
        async let r2 = provider._testEnqueueRequest(timeoutNanoseconds: 2_000_000_000)
        async let r3 = provider._testEnqueueRequest(timeoutNanoseconds: 2_000_000_000)

        // Yield to let all three tasks suspend on the coalesced continuation queue.
        await Task.yield()
        #expect(provider.pendingContinuationCount == 3)

        provider._testCompletePending(with: expected)
        let results = await [r1, r2, r3]
        #expect(results == [expected, expected, expected])
        #expect(provider.pendingContinuationCount == 0)
    }

    @Test("WeatherMonitor start/stop is idempotent")
    func weatherMonitorIdempotentLifecycle() {
        let monitor = WeatherMonitor()
        #expect(!monitor.isMonitoring)
        monitor.stop()
        #expect(!monitor.isMonitoring)

        monitor.start()
        monitor.start()
        #expect(monitor.isMonitoring)

        monitor.stop()
        monitor.stop()
        #expect(!monitor.isMonitoring)
    }

    @Test("BMKGClient does not fallback to first wilayah on mismatch and respects WIB/WITA/WIT timezones")
    func bmkgMatchingAndTimezones() {
        let candidates = [
            (code: "32.76.01.1001", name: "Pancoran Mas"),
            (code: "32.76.01.1002", name: "Depok Jaya")
        ]
        #expect(BMKGClient.matchWilayahCode(query: "Depok Jaya", in: candidates) == "32.76.01.1002")
        #expect(BMKGClient.matchWilayahCode(query: "Desa Tidak Ada", in: candidates) == nil)
        #expect(BMKGClient.matchWilayahCode(query: "", in: candidates) == nil)

        // WIB (32 -> UTC+7), WITA (51 Bali -> UTC+8), WIT (91 Papua -> UTC+9)
        let wib = BMKGClient.parseBMKGDate("2026-12-17 12:00:00", adm4Code: "32.76.01.1001")
        let wita = BMKGClient.parseBMKGDate("2026-12-17 12:00:00", adm4Code: "51.03.01.1001")
        let wit = BMKGClient.parseBMKGDate("2026-12-17 12:00:00", adm4Code: "91.03.01.1001")

        #expect(wib != nil && wita != nil && wit != nil)
        if let wib, let wita, let wit {
            // Same local wall clock 12:00 occurs 1 hour earlier in UTC for WITA vs WIB, and 2 hours earlier for WIT vs WIB.
            #expect(abs(wib.timeIntervalSince(wita) - 3600) < 1)
            #expect(abs(wib.timeIntervalSince(wit) - 7200) < 1)
        }
    }

    @Test("RainEnsembleEngine formats Indonesian alerts and respects timezone offset")
    func rainEnsembleIndonesianAndTimezone() {
        let now = makeUTCDate(2026, 12, 17, 6, 0) // 14:00 WITA (+08:00)
        let window = RainWindow(
            start: now.addingTimeInterval(20 * 60),
            end: now.addingTimeInterval(80 * 60), // 07:20 UTC -> 15:20 WITA
            peakRateMMPerHour: 4.0,
            maxChance: 0.8,
            intensity: .moderate,
            agreeingSources: 4,
            totalSources: 5
        )
        let alertID = RainEnsembleEngine.buildAlert(
            windows: [window],
            now: now,
            upcomingClassName: "Struktur Data",
            upcomingClassStart: now.addingTimeInterval(30 * 60),
            language: .id,
            utcOffsetSeconds: 8 * 3600
        )
        #expect(alertID.headline.contains("15:20"))
        #expect(alertID.headline.contains("Hujan"))
        #expect(alertID.umbrellaClassPrompt == "Bawa payung untuk Struktur Data")

        let dryID = RainEnsembleEngine.buildAlert(windows: [], now: now, language: .id)
        #expect(dryID.headline.contains("Tidak ada hujan"))
    }
}
