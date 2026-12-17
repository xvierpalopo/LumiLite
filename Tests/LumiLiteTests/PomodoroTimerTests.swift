import Foundation
import Testing
@testable import LumiLiteCore

@Suite("PomodoroTimer")
@MainActor
struct PomodoroTimerTests {
    @Test("Start, pause, and reset manage timer lifecycle")
    func startPauseResetAndTimerLifecycle() {
        let config = PomodoroConfig(focusDuration: 1500, shortBreakDuration: 300, longBreakDuration: 900, cyclesBeforeLongBreak: 4, soundEnabled: false)
        let timer = PomodoroTimer(config: config)

        #expect(!timer.isRunning)
        #expect(!timer.hasActiveTimer)
        #expect(timer.formattedRemaining == "25:00")

        timer.start()
        #expect(timer.isRunning)
        #expect(timer.hasActiveTimer)

        timer.pause()
        #expect(!timer.isRunning)
        #expect(!timer.hasActiveTimer)

        timer.reset()
        #expect(timer.runState == .idle)
        #expect(abs(timer.remainingSeconds - 1500) < 0.1)
        #expect(!timer.hasActiveTimer)
    }

    @Test("Completed focus cycles advance to long break after four focus sessions while skip does not inflate count")
    func skipAdvancesCyclesToLongBreakAfterFourFocusSessions() {
        let config = PomodoroConfig(focusDuration: 600, shortBreakDuration: 120, longBreakDuration: 300, cyclesBeforeLongBreak: 4, soundEnabled: false)
        let timer = PomodoroTimer(config: config)

        for cycle in 1...3 {
            #expect(timer.phase == .focus)
            timer.start()
            timer.tick(now: Date().addingTimeInterval(601))
            #expect(timer.completedFocusSessions == cycle)
            #expect(timer.phase == .shortBreak)
            timer.skipPhase()
        }

        #expect(timer.phase == .focus)
        timer.start()
        timer.tick(now: Date().addingTimeInterval(601))
        #expect(timer.completedFocusSessions == 4)
        #expect(timer.phase == .longBreak)
        timer.stopSession()
    }

    @Test("PomodoroTimer emits start, pause, resume, and finish study transitions for LocalStudyTrackerStore")
    func pomodoroStudyTransitionsWireToTracker() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-pomo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tracker = LocalStudyTrackerStore(directoryURL: tempDir)
        let config = PomodoroConfig(focusDuration: 1500, shortBreakDuration: 300, longBreakDuration: 900, cyclesBeforeLongBreak: 4, soundEnabled: false)
        let timer = PomodoroTimer(config: config)

        var transitions: [StudySyncTransition] = []
        timer.onStudyTransition = { transition, phase in
            guard phase == .focus else { return }
            transitions.append(transition)
            switch transition {
            case .start: tracker.startSession(mode: .pomodoro, label: "Focus")
            case .pause: tracker.pauseSession()
            case .resume: tracker.resumeSession()
            case .finish: _ = tracker.finishSession()
            }
        }

        timer.start()
        #expect(tracker.activeSession != nil)
        #expect(tracker.activeSession?.isPaused == false)

        timer.pause()
        #expect(tracker.activeSession?.isPaused == true)

        timer.start()
        #expect(tracker.activeSession?.isPaused == false)

        timer.reset()
        #expect(tracker.activeSession == nil)
        #expect(transitions == [.start, .pause, .resume, .finish])
    }
}
