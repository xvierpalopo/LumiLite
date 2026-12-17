import AppKit
import Foundation
import Observation

@MainActor
@Observable
public final class PomodoroTimer {
    public private(set) var phase: PomodoroPhase = .focus
    public private(set) var runState: PomodoroRunState = .idle
    public var config: PomodoroConfig
    public private(set) var remainingSeconds: TimeInterval
    public private(set) var completedFocusSessions: Int = 0
    public var onPhaseCompleted: ((PomodoroPhase) -> Void)?
    public var onStudyTransition: ((StudySyncTransition, PomodoroPhase) -> Void)?
    /// Fired after Lumi-style auto-advance starts the next phase (`Focus time` / `Break time` notices).
    public var onPhaseAdvanced: ((PomodoroPhase, Int) -> Void)?
    /// "What are you working on?" (shared with Stopwatch, max 80 like Lumi's combobox).
    public var task: String = ""
    /// Lumi (`Yr`) starts the next phase automatically when one ends or is skipped while active.
    public var autoAdvance: Bool = true

    private var timer: Timer?

    public init(config: PomodoroConfig = PomodoroConfig()) {
        self.config = config
        self.remainingSeconds = config.duration(for: .focus)
    }

    public var isRunning: Bool {
        if case .running = runState { return true }
        return false
    }

    public var hasActiveTimer: Bool {
        timer != nil
    }

    /// Running or paused (a cycle is in progress).
    public var isActive: Bool {
        switch runState {
        case .running, .paused: return true
        case .idle, .completed: return false
        }
    }

    public var isPaused: Bool {
        if case .paused = runState { return true }
        return false
    }

    /// Break phase of an active cycle: presence shows `resting` (Lumi `h.phase !== "focus"`).
    public var isOnBreak: Bool {
        isActive && phase != .focus
    }

    public var fractionRemaining: Double {
        min(max(remainingSeconds / totalDuration, 0), 1)
    }

    public static func phaseTitle(_ phase: PomodoroPhase, isID: Bool) -> String {
        switch phase {
        case .focus: return "Focus"
        case .shortBreak: return isID ? "Break pendek" : "Short break"
        case .longBreak: return isID ? "Break panjang" : "Long break"
        }
    }

    /// Lumi `{phase} · {n} done`.
    public func statusLine(isID: Bool) -> String {
        let name = Self.phaseTitle(phase, isID: isID)
        return isID ? "\(name) · \(completedFocusSessions) selesai" : "\(name) · \(completedFocusSessions) done"
    }

    public var totalDuration: TimeInterval {
        max(1, config.duration(for: phase))
    }

    public var progress: Double {
        let elapsed = totalDuration - remainingSeconds
        return min(max(elapsed / totalDuration, 0), 1)
    }

    public var formattedRemaining: String {
        FocusTimeFormat.clock(remainingSeconds.rounded(.up))
    }

    public func start() {
        let duration: TimeInterval
        let transition: StudySyncTransition
        switch runState {
        case .running:
            return
        case .paused(let remaining):
            duration = max(1, remaining)
            transition = .resume
        case .idle, .completed:
            duration = config.duration(for: phase)
            transition = .start
        }

        let endDate = Date().addingTimeInterval(duration)
        runState = .running(endDate: endDate)
        remainingSeconds = duration
        scheduleTimer()
        onStudyTransition?(transition, phase)
    }

    public func pause() {
        guard case .running(let endDate) = runState else { return }
        let remaining = max(0, endDate.timeIntervalSinceNow)
        stopTimer()
        remainingSeconds = remaining
        runState = .paused(remaining: remaining)
        onStudyTransition?(.pause, phase)
    }

    public func toggleStartPause() {
        if isRunning {
            pause()
        } else {
            start()
        }
    }

    public func reset() {
        let hadActiveSession = (runState != .idle && runState != .completed)
        let currentPhase = phase
        stopTimer()
        runState = .idle
        remainingSeconds = config.duration(for: phase)
        if hadActiveSession {
            onStudyTransition?(.finish, currentPhase)
        }
    }

    public func selectPhase(_ newPhase: PomodoroPhase) {
        let hadActiveSession = (runState != .idle && runState != .completed)
        let previousPhase = phase
        stopTimer()
        phase = newPhase
        runState = .idle
        remainingSeconds = config.duration(for: newPhase)
        if hadActiveSession {
            onStudyTransition?(.finish, previousPhase)
        }
    }

    public func setFocusMinutes(_ minutes: Int) {
        config.focusDuration = TimeInterval(max(1, minutes) * 60)
        if phase == .focus && !isRunning {
            remainingSeconds = config.focusDuration
            runState = .idle
        }
    }

    public func skipPhase() {
        let hadActiveSession = (runState != .idle && runState != .completed)
        let currentPhase = phase
        stopTimer()
        if hadActiveSession {
            onStudyTransition?(.finish, currentPhase)
        }
        advancePhase(recordCompletion: false)
        if hadActiveSession && autoAdvance {
            start()
            onPhaseAdvanced?(phase, completedFocusSessions)
        }
    }

    /// Lumi `Start focus` (`vo`): a fresh cycle from Focus with 0 done.
    public func startFocusCycle() {
        if isActive { stopSession() }
        phase = .focus
        completedFocusSessions = 0
        runState = .idle
        remainingSeconds = config.duration(for: .focus)
        start()
    }

    /// Lumi `Stop`: ends the cycle, logs the running focus, back to setup.
    public func stopSession() {
        let hadActiveSession = isActive
        let currentPhase = phase
        stopTimer()
        phase = .focus
        completedFocusSessions = 0
        runState = .idle
        remainingSeconds = config.duration(for: .focus)
        if hadActiveSession {
            onStudyTransition?(.finish, currentPhase)
        }
    }

    public func stop() {
        let hadActiveSession = isActive
        let currentPhase = phase
        stopTimer()
        runState = .idle
        if hadActiveSession {
            onStudyTransition?(.finish, currentPhase)
        }
    }

    /// Advances the clock; exposed for deterministic tests.
    public func tick(now: Date) {
        tickInternal(now: now)
    }

    private func scheduleTimer() {
        stopTimer()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        tickInternal(now: Date())
    }

    private func tickInternal(now: Date) {
        guard case .running(let endDate) = runState else {
            stopTimer()
            return
        }
        let remaining = max(0, endDate.timeIntervalSince(now))
        remainingSeconds = remaining

        if remaining <= 0.05 {
            stopTimer()
            let finishedPhase = phase
            if config.soundEnabled && onPhaseCompleted == nil {
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
            onStudyTransition?(.finish, finishedPhase)
            onPhaseCompleted?(finishedPhase)
            advancePhase(recordCompletion: finishedPhase == .focus)
            if autoAdvance {
                start()
                onPhaseAdvanced?(phase, completedFocusSessions)
            }
        }
    }

    private func advancePhase(recordCompletion: Bool) {
        if recordCompletion {
            completedFocusSessions += 1
        }

        switch phase {
        case .focus:
            if recordCompletion && completedFocusSessions > 0 && completedFocusSessions.isMultiple(of: config.cyclesBeforeLongBreak) {
                phase = .longBreak
            } else {
                phase = .shortBreak
            }
        case .shortBreak, .longBreak:
            phase = .focus
        }

        runState = .idle
        remainingSeconds = config.duration(for: phase)
    }
}
