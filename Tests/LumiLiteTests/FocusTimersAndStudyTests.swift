import Foundation
import Testing
@testable import LumiLiteCore

@MainActor
private func makeTracker() -> (LocalStudyTrackerStore, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-focus-\(UUID().uuidString)")
    return (LocalStudyTrackerStore(directoryURL: dir), dir)
}

@MainActor
private func makeCoordinator() -> (FocusSessionCoordinator, URL) {
    let (tracker, dir) = makeTracker()
    let pomo = PomodoroTimer(config: PomodoroConfig(focusDuration: 1500, shortBreakDuration: 300, longBreakDuration: 900, cyclesBeforeLongBreak: 4, soundEnabled: false))
    return (FocusSessionCoordinator(pomodoro: pomo, tracker: tracker), dir)
}

@Suite("Focus timers: Countdown, Pomodoro, Stopwatch")
@MainActor
struct FocusTimerEngineTests {
    @Test("Countdown idle dial shows 0:00 + Pick a time and holds no timer")
    func countdownIdle() {
        let c = CountdownTimerEngine()
        #expect(c.formattedRemaining == "0:00")
        #expect(c.statusText(isID: false) == "Pick a time")
        #expect(c.statusText(isID: true) == "Pilih waktu")
        #expect(!c.hasActiveTimer)
        #expect(CountdownTimerEngine.presetMinutes == [1, 5, 10, 25])
    }

    @Test("Countdown start/pause/resume/cancel lifecycle stops its timer when not running")
    func countdownLifecycle() {
        let c = CountdownTimerEngine()
        let t0 = Date()
        #expect(!c.start(seconds: 0))
        #expect(c.start(seconds: 300, goal: "  Read ch. 4  ", now: t0))
        #expect(c.goal == "Read ch. 4")
        #expect(c.statusText(isID: false) == "Running")
        #expect(c.hasActiveTimer)
        c.tick(now: t0.addingTimeInterval(60))
        #expect(c.formattedRemaining == "4:00")
        c.pause(now: t0.addingTimeInterval(60))
        #expect(c.statusText(isID: false) == "Paused")
        #expect(!c.hasActiveTimer)
        #expect(abs(c.remaining() - 240) < 0.01)
        c.resume(now: t0.addingTimeInterval(500))
        #expect(c.isRunning && c.hasActiveTimer)
        c.cancel()
        #expect(!c.isActive && !c.hasActiveTimer)
        #expect(c.formattedRemaining == "0:00")
    }

    @Test("Countdown finishing fires onFinished with goal and returns to idle")
    func countdownFinish() {
        let c = CountdownTimerEngine()
        var finished: (String?, Bool)?
        c.onFinished = { finished = ($0, $1) }
        let t0 = Date()
        c.start(seconds: 60, goal: "Essay", now: t0)
        c.tick(now: t0.addingTimeInterval(61))
        #expect(finished?.0 == "Essay")
        #expect(finished?.1 == false)
        #expect(!c.isActive && !c.hasActiveTimer)
    }

    @Test("Manual min/sec entry clamps like Lumi (min ≤ 999, sec ≤ 59, digits only)")
    func manualEntry() {
        #expect(CountdownTimerEngine.manualTotalSeconds(minutesText: "2", secondsText: "30") == 150)
        #expect(CountdownTimerEngine.manualTotalSeconds(minutesText: "", secondsText: "75") == 59)
        #expect(CountdownTimerEngine.manualTotalSeconds(minutesText: "1a2", secondsText: "") == 720)
        #expect(CountdownTimerEngine.manualTotalSeconds(minutesText: "99999", secondsText: "0") == 999 * 60)
        #expect(CountdownTimerEngine.manualTotalSeconds(minutesText: "", secondsText: "") == 0)
    }

    @Test("Formatting matches Lumi nA (m:ss) and TP (m:ss.cc)")
    func formatting() {
        #expect(FocusTimeFormat.clock(0) == "0:00")
        #expect(FocusTimeFormat.clock(5399) == "89:59")
        #expect(FocusTimeFormat.stopwatch(0) == "0:00.00")
        #expect(FocusTimeFormat.stopwatch(83.456) == "1:23.45")
        let p = PomodoroTimer()
        #expect(p.formattedRemaining == "25:00")
    }

    @Test("Stopwatch start/stop/lap/reset with split laps, no repeating timer")
    func stopwatch() {
        let s = StopwatchEngine()
        let t0 = Date()
        #expect(s.isPristine())
        s.start(now: t0)
        s.lap(now: t0.addingTimeInterval(10))
        s.lap(now: t0.addingTimeInterval(25))
        #expect(s.lapRows.map(\.number) == [2, 1])
        #expect(s.lapRows.map(\.split) == [15, 10])
        s.stop(now: t0.addingTimeInterval(30))
        #expect(s.elapsed(at: t0.addingTimeInterval(999)) == 30)
        #expect(!s.hasActiveTimer)
        s.start(now: t0.addingTimeInterval(100))
        #expect(s.elapsed(at: t0.addingTimeInterval(105)) == 35)
        s.stop(now: t0.addingTimeInterval(105))
        s.reset()
        #expect(s.isPristine())
        #expect(s.laps.isEmpty)
    }

    @Test("Stopwatch auto-stops after 4 h and reports it")
    func stopwatchAutoStop() {
        let s = StopwatchEngine()
        var fired = false
        s.onAutoStopped = { fired = true }
        let t0 = Date()
        s.start(now: t0)
        s.checkAutoStop(now: t0.addingTimeInterval(3600))
        #expect(s.isRunning && !fired)
        s.checkAutoStop(now: t0.addingTimeInterval(4 * 3600))
        #expect(!s.isRunning && fired)
        #expect(!s.hasActiveTimer)
    }

    @Test("Pomodoro start focus, status line, skip auto-advances without inflating done, Stop resets")
    func pomodoroLumiFlow() {
        let p = PomodoroTimer(config: PomodoroConfig(focusDuration: 1500, shortBreakDuration: 300, longBreakDuration: 900, cyclesBeforeLongBreak: 2, soundEnabled: false))
        var advanced: [(PomodoroPhase, Int)] = []
        p.onPhaseAdvanced = { advanced.append(($0, $1)) }
        p.startFocusCycle()
        #expect(p.isRunning)
        #expect(p.statusLine(isID: false) == "Focus · 0 done")
        // Skipping advances to short break without inflating completed focus count.
        p.skipPhase()
        #expect(p.phase == .shortBreak && p.isRunning)
        #expect(p.statusLine(isID: false) == "Short break · 0 done")
        #expect(p.isOnBreak)
        p.skipPhase()
        #expect(p.phase == .focus)
        // Two naturally completed focus cycles reach long break.
        p.tick(now: Date().addingTimeInterval(1501))
        #expect(p.phase == .shortBreak && p.completedFocusSessions == 1)
        p.skipPhase()
        p.tick(now: Date().addingTimeInterval(1501))
        #expect(p.phase == .longBreak && p.completedFocusSessions == 2)
        #expect(advanced.map(\.0) == [.shortBreak, .focus, .shortBreak, .focus, .longBreak])
        p.stopSession()
        #expect(!p.isActive && p.phase == .focus && p.completedFocusSessions == 0)
        #expect(!p.hasActiveTimer)
    }

    @Test("Pomodoro auto-starts the break when focus time runs out")
    func pomodoroAutoAdvanceOnTick() {
        let p = PomodoroTimer(config: PomodoroConfig(focusDuration: 60, shortBreakDuration: 30, longBreakDuration: 90, cyclesBeforeLongBreak: 4, soundEnabled: false))
        p.startFocusCycle()
        p.tick(now: Date().addingTimeInterval(61))
        #expect(p.phase == .shortBreak)
        #expect(p.isRunning)
        #expect(p.completedFocusSessions == 1)
        p.stopSession()
    }
}

@Suite("Focus session coordinator: Study logging & presence")
@MainActor
struct FocusSessionCoordinatorTests {
    @Test("Pomodoro break publishes resting, focus studying, stop here")
    func pomodoroBreakIsResting() {
        let (fc, dir) = makeCoordinator()
        defer { try? FileManager.default.removeItem(at: dir) }
        var publishes = 0
        fc.onPresenceChanged = { publishes += 1 }

        #expect(fc.presenceState() == .here)
        fc.startPomodoro()
        #expect(fc.presenceState() == .studying)
        fc.skipPomodoroPhase()
        #expect(fc.pomodoro.phase == .shortBreak)
        #expect(fc.tracker.activeSession == nil)
        #expect(fc.presenceState() == .resting)
        fc.cancelTimed()
        #expect(fc.presenceState() == .here)
        #expect(publishes >= 3)
    }

    @Test("Presence payload carries resting from the timer stack even without a session")
    func payloadUsesTimerState() {
        let payload = SocialCoordinator.studyPresencePayload(
            userId: "u1", activeSession: nil, shareStudy: true, todayMinutes: 12, timerState: .resting
        )
        #expect(payload["state"] == .string("resting"))
        #expect(payload["todayMin"] == .int(12))
        let legacy = SocialCoordinator.studyPresencePayload(userId: "u1", activeSession: nil, shareStudy: false, todayMinutes: 0)
        #expect(legacy["state"] == .string("here"))
    }

    @Test("Countdown with goal logs a session labelled with the goal; pause is resting")
    func countdownLogsStudy() {
        let (fc, dir) = makeCoordinator()
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date()
        #expect(fc.startCountdown(seconds: 600, goal: "Kalkulus", now: t0))
        #expect(fc.tracker.activeSession?.label == "Kalkulus")
        fc.pauseTimed(now: t0.addingTimeInterval(120))
        #expect(fc.presenceState() == .resting)
        fc.resumeTimed(now: t0.addingTimeInterval(130))
        #expect(fc.presenceState() == .studying)
        fc.cancelTimed(now: t0.addingTimeInterval(310))
        #expect(fc.tracker.activeSession == nil)
        #expect(fc.tracker.sessions.first?.label == "Kalkulus")
        #expect(fc.tracker.sessions.first?.minutes == 5)
        #expect(!fc.countdown.hasActiveTimer)
    }

    @Test("Countdown finishing raises Time's up / Timer done / Study session done")
    func countdownNotices() {
        let (fc, dir) = makeCoordinator()
        defer { try? FileManager.default.removeItem(at: dir) }
        var notices: [FocusNotice] = []
        fc.onNotice = { notices.append($0) }
        let t0 = Date()
        fc.startCountdown(seconds: 60, goal: "Essay", now: t0)
        fc.countdown.tick(now: t0.addingTimeInterval(61))
        fc.startCountdown(seconds: 60, now: t0)
        fc.countdown.tick(now: t0.addingTimeInterval(61))
        fc.startStudySession(label: "Linear algebra", minutes: 1, now: t0)
        fc.countdown.tick(now: t0.addingTimeInterval(61))
        #expect(notices == [.timesUp(goal: "Essay"), .timerDone, .studySessionDone(label: "Linear algebra")])
        #expect(FocusNotice.timesUp(goal: "Essay").title(isID: false) == "Time's up")
    }

    @Test("Modes are exclusive: stopwatch start ends the countdown and logs it")
    func exclusivity() {
        let (fc, dir) = makeCoordinator()
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date()
        fc.startCountdown(seconds: 1500, goal: "A", now: t0)
        fc.pomodoro.task = "Reading"
        fc.toggleStopwatch(now: t0.addingTimeInterval(180))
        #expect(!fc.countdown.isActive)
        #expect(fc.stopwatch.isRunning)
        #expect(fc.tracker.activeSession?.mode == .stopwatch)
        #expect(fc.tracker.activeSession?.label == "Reading")
        #expect(fc.tracker.sessions.first?.label == "A")
        fc.toggleStopwatch(now: t0.addingTimeInterval(300))
        #expect(fc.tracker.activeSession == nil)
        #expect(fc.presenceState(now: t0.addingTimeInterval(400)) == .resting)
        #expect(fc.presenceState(now: t0.addingTimeInterval(300 + 31 * 60)) == .here)
        fc.startPomodoro()
        #expect(!fc.stopwatch.isRunning)
        fc.cancelTimed()
    }

    @Test("Study banner Stop saves the note and stops the owning timer")
    func stopWithNote() {
        let (fc, dir) = makeCoordinator()
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date()
        fc.startStudySession(label: "OS", minutes: 25, now: t0)
        let record = fc.stopActiveStudy(note: "Finished paging", now: t0.addingTimeInterval(600))
        #expect(record?.note == "Finished paging")
        #expect(record?.minutes == 10)
        #expect(!fc.countdown.isActive)
        #expect(fc.startStudySession(label: "", minutes: 0) == false)
    }

    @Test("To-do suggestions are open and unique by title")
    func todoSuggestions() {
        let items = [TodoItem(title: "A"), TodoItem(title: "A"), TodoItem(title: "B", isDone: true), TodoItem(title: "C")]
        #expect(FocusSessionCoordinator.todoSuggestions(items).map(\.title) == ["A", "C"])
    }
}

@Suite("Study dashboard: Today, This week, streak, Week/Month, history")
@MainActor
struct StudyDashboardTests {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return c
    }

    private func day(_ offset: Int, from now: Date) -> String {
        SocialDateCodec.dayKey(for: cal.date(byAdding: .day, value: offset, to: now)!, calendar: cal)
    }

    @Test("Today / This week (rolling 7 days) / Day streak with live minutes")
    func cards() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 15))!
        var days: [String: StudyDayRecord] = [:]
        for (off, m) in [(0, 20), (-1, 60), (-2, 30), (-4, 45), (-7, 500)] {
            let k = day(off, from: now)
            days[k] = StudyDayRecord(day: k, minutes: m)
        }
        let active = ActiveLocalStudySession(mode: .pomodoro, label: "X", startedAt: now.addingTimeInterval(-600), activeSegmentStartedAt: now.addingTimeInterval(-600))
        let d = StudyDashboard(now: now, calendar: cal, daysByKey: days, sessions: [], activeSession: active)
        #expect(d.todayMinutes == 30)
        #expect(d.weekMinutes == 20 + 60 + 30 + 45 + 10)
        #expect(d.dayStreak == 3)
        #expect(StudyDashboard.formatMinutes(0) == "0m")
        #expect(StudyDashboard.formatMinutes(80) == "1h 20m")
        #expect(StudyDashboard.formatMinutes(120) == "2h")
    }

    @Test("Streak counts from yesterday when today is still empty")
    func streakFromYesterday() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9))!
        var days: [String: StudyDayRecord] = [:]
        for off in [-1, -2] {
            let k = day(off, from: now)
            days[k] = StudyDayRecord(day: k, minutes: 10)
        }
        #expect(StudyDashboard(now: now, calendar: cal, daysByKey: days, sessions: []).dayStreak == 2)
        #expect(StudyDashboard(now: now, calendar: cal, daysByKey: [:], sessions: []).dayStreak == 0)
    }

    @Test("Week bars: 7 days ending today, floor 30 min peak, weekday letters")
    func weekBars() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))! // Thursday
        let k = day(-1, from: now)
        let d = StudyDashboard(now: now, calendar: cal, daysByKey: [k: StudyDayRecord(day: k, minutes: 15)], sessions: [])
        let bars = d.weekBars(isID: false)
        #expect(bars.count == 7)
        #expect(bars.last?.isToday == true)
        #expect(bars.last?.weekdayLetter == "T")
        #expect(bars[5].heightFraction == 0.5)
        #expect(bars[0].heightFraction == 0.04)
        #expect(d.weekBars(isID: true).last?.weekdayLetter == "K")
    }

    @Test("Month grid: 30 days Monday-first, padded rows of 7; heat levels")
    func monthGrid() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        let d = StudyDashboard(now: now, calendar: cal, daysByKey: [:], sessions: [])
        let grid = d.monthGrid
        #expect(grid.allSatisfy { $0.count == 7 })
        #expect(grid.flatMap { $0 }.compactMap { $0 }.count == 30)
        #expect(grid.flatMap { $0 }.compactMap { $0 }.last == d.todayKey)
        // Nov 18 2026 is a Wednesday → two leading blanks.
        #expect(grid[0][0] == nil && grid[0][1] == nil && grid[0][2] != nil)
        #expect(StudyDashboard.heatLevel(minutes: 0, peak: 200) == 0)
        #expect(StudyDashboard.heatLevel(minutes: 20, peak: 60) == 1)
        #expect(StudyDashboard.heatLevel(minutes: 100, peak: 120) == 4)
    }

    @Test("Day line segments and history day headers")
    func segmentsAndHistory() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 20))!
        let s1 = StudySessionRecord(label: "A", startedAt: cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 6))!, minutes: 60)
        let s2 = StudySessionRecord(label: "B", startedAt: cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!, minutes: 30)
        let s3 = StudySessionRecord(label: "C", startedAt: cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!, minutes: 30)
        let d = StudyDashboard(now: now, calendar: cal, daysByKey: [:], sessions: [s3, s1, s2])
        let segs = d.segments(on: d.todayKey)
        #expect(segs.map(\.session.label) == ["A", "B"])
        #expect(abs(segs[0].left - 0.25) < 0.0001)
        #expect(abs(segs[0].width - 1.0 / 24.0) < 0.0001)
        let rows = d.historyRows(limit: 8)
        #expect(rows.map(\.session.label) == ["B", "A", "C"])
        #expect(rows.map { $0.dayHeader != nil } == [true, false, true])
        #expect(d.historyRows(limit: 1).count == 1)
        #expect(d.dayLabel(d.todayKey, isID: false, locale: Locale(identifier: "en_US")) == "Today")
        #expect(d.dayLabel(day(-1, from: now), isID: true, locale: Locale(identifier: "id_ID")) == "Kemarin")
    }

    @Test("History persists, Clear keeps day totals, cap is 1000")
    func historyPersistence() {
        let (tracker, dir) = makeTracker()
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date()
        tracker.startSession(mode: .pomodoro, label: "Bio", subject: "Bio", now: t0)
        tracker.finishSession(note: "ch 3", now: t0.addingTimeInterval(300))
        let reloaded = LocalStudyTrackerStore(directoryURL: dir)
        #expect(reloaded.sessions.first?.label == "Bio")
        #expect(reloaded.sessions.first?.note == "ch 3")
        reloaded.clearHistory()
        #expect(LocalStudyTrackerStore(directoryURL: dir).sessions.isEmpty)
        #expect(reloaded.computeStats(now: t0).todayMinutes == 5)
        #expect(LocalStudyTrackerStore.historyLimit == 1000)
    }

    @Test("Top subjects and studying-now summary text")
    func subjectsAndSummary() {
        let now = Date()
        let k = SocialDateCodec.dayKey(for: now)
        let d = StudyDashboard(now: now, daysByKey: [k: StudyDayRecord(day: k, minutes: 90, subjects: ["OS": 60, "DB": 30])], sessions: [])
        #expect(d.topSubjects(month: false).map(\.label) == ["OS", "DB"])

        let empty = SocialCoordinator.studyingNowSummary(presences: [:], friendIds: [], currentUserId: "me")
        #expect(empty.title(isID: false) == "Nobody studying right now")
        #expect(empty.subtitle(isID: false) == "See how your groups are doing")
        let busy = SocialCoordinator.studyingNowSummary(
            presences: [
                "me": FriendPresence(id: "me", state: "studying"),
                "f1": FriendPresence(id: "f1", state: "studying"),
                "g1": FriendPresence(id: "g1", state: "studying"),
                "g2": FriendPresence(id: "g2", state: "resting")
            ],
            friendIds: ["f1"],
            currentUserId: "me"
        )
        #expect(busy.title(isID: false) == "2 studying now")
        #expect(busy.subtitle(isID: false) == "1 friend · 1 in your groups")
    }
}
