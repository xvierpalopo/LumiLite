import Foundation
import Observation

/// User-facing notices Lumi raises from the timer stack (shown as island alerts).
public enum FocusNotice: Equatable, Sendable {
    /// Countdown with a goal ended: "Time's up" · goal.
    case timesUp(goal: String)
    /// Plain countdown ended: "Timer done".
    case timerDone
    /// Study › "Start study session" ended: "Study session done" · label.
    case studySessionDone(label: String?)
    /// Pomodoro auto-advanced into Focus: "Focus time" · "{task} · session {n}" / "Session {n}".
    case focusTime(task: String?, session: Int)
    /// Pomodoro auto-advanced into a break: "Break time" · "{n} done" / "Long break" · "{n} done · stretch your legs".
    case breakTime(isLong: Bool, done: Int)
    /// Stopwatch hit 4 h: "Logged 4h of study" · "Start the stopwatch again to keep counting".
    case stopwatchLogged(hours: Int)

    public func title(isID: Bool) -> String {
        switch self {
        case .timesUp: return isID ? "Waktu habis" : "Time's up"
        case .timerDone: return isID ? "Timer selesai" : "Timer done"
        case .studySessionDone: return isID ? "Sesi belajar selesai" : "Study session done"
        case .focusTime: return isID ? "Waktunya fokus" : "Focus time"
        case .breakTime(let isLong, _):
            if isLong { return isID ? "Break panjang" : "Long break" }
            return isID ? "Waktunya istirahat" : "Break time"
        case .stopwatchLogged(let h): return isID ? "Tercatat \(h) jam belajar" : "Logged \(h)h of study"
        }
    }

    public func subtitle(isID: Bool) -> String {
        switch self {
        case .timesUp(let goal): return goal
        case .timerDone: return ""
        case .studySessionDone(let label): return label ?? ""
        case .focusTime(let task, let n):
            if let task, !task.isEmpty { return isID ? "\(task) · sesi \(n)" : "\(task) · session \(n)" }
            return isID ? "Sesi \(n)" : "Session \(n)"
        case .breakTime(let isLong, let done):
            if isLong { return isID ? "\(done) selesai · regangkan kakimu" : "\(done) done · stretch your legs" }
            return isID ? "\(done) selesai" : "\(done) done"
        case .stopwatchLogged:
            return isID ? "Mulai stopwatch lagi untuk terus menghitung" : "Start the stopwatch again to keep counting"
        }
    }
}

/// Presence state Lumi tracks on `study-<gid>` (`Wr`): studying / resting / here.
public enum StudyPresenceState: String, Equatable, Sendable {
    case studying
    case resting
    case here
}

/// Owns the three timer modes and keeps them mutually exclusive exactly like Lumi:
/// one countdown slot shared by Timer/Pomodoro/Study sessions, plus the stopwatch.
/// Every start/pause/resume/stop is mirrored into `LocalStudyTrackerStore` so the Study page,
/// streaks, history and `study_days`/`study_sessions` sync see the same sessions.
@MainActor
@Observable
public final class FocusSessionCoordinator {
    /// Lumi keeps the stopwatch "resting" for 30 min after the last session ends.
    public static let stopwatchRestWindow: TimeInterval = 30 * 60

    public var mode: FocusTimerMode = .timer
    public let countdown: CountdownTimerEngine
    public let pomodoro: PomodoroTimer
    public let stopwatch: StopwatchEngine
    public let tracker: LocalStudyTrackerStore

    public var userIdProvider: () -> String = { "local" }
    /// Called whenever studying/resting/here may have changed.
    public var onPresenceChanged: (() -> Void)?
    public var onNotice: ((FocusNotice) -> Void)?

    public init(
        pomodoro: PomodoroTimer,
        tracker: LocalStudyTrackerStore,
        countdown: CountdownTimerEngine? = nil,
        stopwatch: StopwatchEngine? = nil
    ) {
        self.pomodoro = pomodoro
        self.tracker = tracker
        self.countdown = countdown ?? CountdownTimerEngine()
        self.stopwatch = stopwatch ?? StopwatchEngine()
        wire()
        if !self.countdown.isActive && !self.pomodoro.isActive && !self.stopwatch.isRunning && self.tracker.activeSession != nil {
            self.tracker.reconcileStaleActiveSession(userId: userIdProvider())
        }
    }

    // MARK: - Derived state

    /// Countdown or Pomodoro owns the shared timer slot (header ring + pill).
    public var hasTimedSession: Bool {
        countdown.isActive || pomodoro.isActive
    }

    public var isStopwatchSession: Bool {
        tracker.activeSession?.mode == .stopwatch && stopwatch.isRunning
    }

    public func presenceState(now: Date = Date()) -> StudyPresenceState {
        if let active = tracker.activeSession, !active.isPaused { return .studying }
        if pomodoro.isOnBreak || pomodoro.isPaused || countdown.isPaused || tracker.activeSession?.isPaused == true {
            return .resting
        }
        if !stopwatch.isRunning, stopwatch.baseSeconds > 0, let stoppedAt = stopwatch.lastStoppedAt,
           now.timeIntervalSince(stoppedAt) < Self.stopwatchRestWindow {
            return .resting
        }
        return .here
    }

    /// Goal / task suggestions from open to-dos, de-duplicated by title (Lumi `p` memo).
    public static func todoSuggestions(_ items: [TodoItem]) -> [TodoItem] {
        var seen = Set<String>()
        return items.filter { !$0.isDone && seen.insert($0.title).inserted }
    }

    // MARK: - Countdown (Timer mode / Study)

    @discardableResult
    public func startCountdown(
        seconds: TimeInterval,
        goal: String? = nil,
        todoId: UUID? = nil,
        isStudySession: Bool = false,
        now: Date = Date()
    ) -> Bool {
        guard seconds > 0 else { return false }
        endEverything(now: now)
        guard countdown.start(seconds: seconds, goal: goal, todoId: todoId, isStudySession: isStudySession, now: now) else {
            return false
        }
        let label = countdown.goal ?? "Focus"
        tracker.startSession(mode: .pomodoro, label: label, subject: label, userId: userIdProvider(), now: now)
        onPresenceChanged?()
        return true
    }

    /// Study › "Study on my own": a countdown flagged as a study session (≤ 480 min).
    @discardableResult
    public func startStudySession(label: String, minutes: Int, todoId: UUID? = nil, now: Date = Date()) -> Bool {
        let clamped = min(max(0, minutes), 480)
        guard clamped >= 1 else { return false }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return startCountdown(
            seconds: TimeInterval(clamped * 60),
            goal: trimmed.isEmpty ? "Focus" : trimmed,
            todoId: todoId,
            isStudySession: true,
            now: now
        )
    }

    public func pauseTimed(now: Date = Date()) {
        if countdown.isRunning {
            countdown.pause(now: now)
            tracker.pauseSession(userId: userIdProvider(), now: now)
            onPresenceChanged?()
        } else if pomodoro.isRunning {
            pomodoro.pause()
        }
    }

    public func resumeTimed(now: Date = Date()) {
        if countdown.isPaused {
            countdown.resume(now: now)
            tracker.resumeSession(userId: userIdProvider(), now: now)
            onPresenceChanged?()
        } else if pomodoro.isPaused {
            pomodoro.start()
        }
    }

    /// Lumi `Cancel` (Timer) / `Stop` (Pomodoro): logs what ran, clears the slot.
    public func cancelTimed(now: Date = Date()) {
        if countdown.isActive {
            countdown.cancel()
            tracker.finishSession(userId: userIdProvider(), now: now)
        }
        if pomodoro.isActive {
            pomodoro.stopSession()
        }
        onPresenceChanged?()
    }

    // MARK: - Pomodoro

    public func startPomodoro(now: Date = Date()) {
        endEverything(now: now)
        pomodoro.startFocusCycle()
    }

    public func skipPomodoroPhase() {
        guard pomodoro.isActive else { return }
        pomodoro.skipPhase()
    }

    // MARK: - Stopwatch

    /// Lumi `Start/Stop` toggle (`Nn`): starting ends any other session and opens a stopwatch session.
    public func toggleStopwatch(now: Date = Date()) {
        if stopwatch.isRunning {
            stopwatch.stop(now: now)
            tracker.finishSession(userId: userIdProvider(), now: now)
            scheduleRestExpiry()
        } else {
            endEverything(now: now)
            stopwatch.start(now: now)
            let task = pomodoro.task.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = task.isEmpty ? "Focus" : task
            tracker.startSession(mode: .stopwatch, label: label, subject: label, userId: userIdProvider(), now: now)
        }
        onPresenceChanged?()
    }

    /// `Lap` while running, `Reset` while stopped.
    public func lapOrResetStopwatch(now: Date = Date()) {
        if stopwatch.isRunning {
            stopwatch.lap(now: now)
        } else {
            stopwatch.reset()
            if tracker.activeSession?.mode == .stopwatch {
                tracker.finishSession(userId: userIdProvider(), now: now)
            }
            onPresenceChanged?()
        }
    }

    /// Cleanly terminates all timers and finishes any active study session on app quit/shutdown.
    public func shutdown(now: Date = Date()) {
        restExpiryWork?.cancel()
        restExpiryWork = nil
        endEverything(now: now)
        onPresenceChanged?()
    }

    // MARK: - Study banner Stop (with optional note)

    /// Lumi `go`: saves the running session with the note; stops the owning timer.
    @discardableResult
    public func stopActiveStudy(note: String?, now: Date = Date()) -> StudySessionRecord? {
        let wasStopwatch = tracker.activeSession?.mode == .stopwatch
        let record = tracker.finishSession(note: note, userId: userIdProvider(), now: now)
        if wasStopwatch {
            stopwatch.stop(now: now)
        } else {
            countdown.cancel()
            if pomodoro.isActive { pomodoro.stopSession() }
        }
        onPresenceChanged?()
        return record
    }

    // MARK: - Private

    private var restExpiryWork: DispatchWorkItem?

    /// One-shot (not a loop): re-publishes presence when the 30 min stopwatch rest window closes.
    private func scheduleRestExpiry() {
        restExpiryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.onPresenceChanged?() }
        }
        restExpiryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopwatchRestWindow + 1, execute: work)
    }

    /// Lumi `Mn()` + clearing the shared slot before any new start.
    private func endEverything(now: Date) {
        if countdown.isActive { countdown.cancel() }
        if pomodoro.isActive { pomodoro.stopSession() }
        if stopwatch.isRunning { stopwatch.stop(now: now) }
        if tracker.activeSession != nil {
            tracker.finishSession(userId: userIdProvider(), now: now)
        }
    }

    private func wire() {
        countdown.onFinished = { [weak self] goal, isStudy in
            guard let self else { return }
            let label = self.tracker.activeSession?.label
            self.tracker.finishSession(userId: self.userIdProvider())
            if isStudy {
                self.onNotice?(.studySessionDone(label: (label == nil || label == "Focus") ? nil : label))
            } else if let goal {
                self.onNotice?(.timesUp(goal: goal))
            } else {
                self.onNotice?(.timerDone)
            }
            self.onPresenceChanged?()
        }

        pomodoro.onStudyTransition = { [weak self] transition, phase in
            guard let self else { return }
            if phase == .focus {
                let uid = self.userIdProvider()
                switch transition {
                case .start:
                    let task = self.pomodoro.task.trimmingCharacters(in: .whitespacesAndNewlines)
                    let label = task.isEmpty ? "Focus" : task
                    self.tracker.startSession(mode: .pomodoro, label: label, subject: label, userId: uid)
                case .pause:
                    self.tracker.pauseSession(userId: uid)
                case .resume:
                    self.tracker.resumeSession(userId: uid)
                case .finish:
                    self.tracker.finishSession(userId: uid)
                }
            }
            self.onPresenceChanged?()
        }

        pomodoro.onPhaseAdvanced = { [weak self] phase, done in
            guard let self else { return }
            switch phase {
            case .focus:
                let task = self.pomodoro.task.trimmingCharacters(in: .whitespacesAndNewlines)
                self.onNotice?(.focusTime(task: task.isEmpty ? nil : task, session: done + 1))
            case .shortBreak:
                self.onNotice?(.breakTime(isLong: false, done: done))
            case .longBreak:
                self.onNotice?(.breakTime(isLong: true, done: done))
            }
        }

        stopwatch.onAutoStopped = { [weak self] in
            guard let self else { return }
            let stopTime = self.stopwatch.lastStoppedAt ?? Date()
            self.tracker.finishSession(userId: self.userIdProvider(), now: stopTime)
            self.onNotice?(.stopwatchLogged(hours: Int(StopwatchEngine.autoStopSeconds / 3600)))
            self.onPresenceChanged?()
        }
    }
}

// MARK: - Study ↔ People presence

extension SocialCoordinator {
    /// Single wiring point between the Timer/Pomodoro/Stopwatch stack and SeeLumi presence:
    /// every studying/resting/here change re-publishes `study-<gid>` presence for the signed-in user.
    public func bindFocusSession(_ focus: FocusSessionCoordinator) {
        focus.userIdProvider = { [weak self] in self?.currentUserId ?? "local" }
        focus.onPresenceChanged = { [weak self] in self?.publishStudyPresence() }
        presenceStateProvider = { [weak focus] in focus?.presenceState() ?? .here }
    }
}

// MARK: - To-do → Timer ("Start working on {title}")

extension FocusSessionCoordinator {
    /// Starts a focus countdown with the task as goal and marks it "Working on it now" in To-do.
    @discardableResult
    public func startWorking(on item: TodoItem, todos: TodoStore, focusSeconds: TimeInterval, now: Date = Date()) -> Bool {
        guard !item.isDone else { return false }
        mode = .timer
        guard startCountdown(seconds: max(60, focusSeconds), goal: item.title, todoId: item.id, now: now) else { return false }
        todos.startWorking(on: item.id)
        bindTodoStore(todos)
        return true
    }

    /// Stops an active task-bound countdown whenever that task is completed or deleted in `TodoStore`.
    public func bindTodoStore(_ todos: TodoStore) {
        todos.onTaskFinishedOrDeleted = { [weak self] taskID in
            guard let self else { return }
            if self.countdown.isActive && self.countdown.todoId == taskID {
                self.cancelTimed()
            }
        }
    }

    /// True while this task's countdown occupies the timer slot (drives "Working on it now").
    public func isWorking(on itemID: UUID) -> Bool {
        countdown.isActive && countdown.todoId == itemID
    }
}
