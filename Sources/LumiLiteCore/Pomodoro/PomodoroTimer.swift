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

    public var totalDuration: TimeInterval {
        max(1, config.duration(for: phase))
    }

    public var progress: Double {
        let elapsed = totalDuration - remainingSeconds
        return min(max(elapsed / totalDuration, 0), 1)
    }

    public var formattedRemaining: String {
        let clamped = max(0, Int(remainingSeconds.rounded(.up)))
        let minutes = clamped / 60
        let seconds = clamped % 60
        return String(format: "%02d:%02d", minutes, seconds)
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
        advancePhase(recordCompletion: phase == .focus)
    }

    public func stop() {
        stopTimer()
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
        guard case .running(let endDate) = runState else {
            stopTimer()
            return
        }
        let remaining = max(0, endDate.timeIntervalSinceNow)
        remainingSeconds = remaining

        if remaining <= 0.05 {
            stopTimer()
            let finishedPhase = phase
            if config.soundEnabled {
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
            onStudyTransition?(.finish, finishedPhase)
            onPhaseCompleted?(finishedPhase)
            advancePhase(recordCompletion: finishedPhase == .focus)
        }
    }

    private func advancePhase(recordCompletion: Bool) {
        if recordCompletion {
            completedFocusSessions += 1
        }

        switch phase {
        case .focus:
            if completedFocusSessions > 0 && completedFocusSessions.isMultiple(of: config.cyclesBeforeLongBreak) {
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
