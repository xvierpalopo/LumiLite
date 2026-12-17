import Foundation
import Observation

/// Segmented modes on the Focus › Timer page, in Lumi's exact order (`FP`): Timer | Pomodoro | Stopwatch.
public enum FocusTimerMode: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case timer
    case pomodoro
    case stopwatch

    public var id: String { rawValue }

    public func title(isID: Bool) -> String {
        switch self {
        case .timer: return "Timer"
        case .pomodoro: return "Pomodoro"
        case .stopwatch: return "Stopwatch"
        }
    }
}

/// Shared formatting identical to Lumi's helpers.
public enum FocusTimeFormat {
    /// Lumi `nA`: `m:ss`, minutes may exceed 59 (`90:00`).
    public static func clock(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds.rounded(.down)))
        return "\(t / 60):" + String(format: "%02d", t % 60)
    }

    /// Lumi `TP` stopwatch: `m:ss.cc`.
    public static func stopwatch(_ seconds: TimeInterval) -> String {
        let ms = max(0, Int((seconds * 1000).rounded(.down)))
        let centis = (ms / 10) % 100
        let secs = (ms / 1000) % 60
        return "\(ms / 60_000):" + String(format: "%02d.%02d", secs, centis)
    }
}

// MARK: - Countdown (Timer mode + Study "Start study session")

public enum CountdownRunState: Equatable, Sendable {
    case idle
    case running(endDate: Date)
    case paused(remaining: TimeInterval)
}

/// Lumi `cN` countdown: presets 1/5/10/25 min, manual `min`/`sec` (min ≤ 999, sec ≤ 59, total ≤ 99 h).
/// Holds a 1 s repeating timer only while running; idle/paused keeps zero timers alive.
@MainActor
@Observable
public final class CountdownTimerEngine {
    public static let presetMinutes: [Int] = [1, 5, 10, 25]
    public static let maxTotalSeconds: TimeInterval = 356_400
    public static let maxManualMinutes = 999
    public static let maxManualSeconds = 59

    public private(set) var runState: CountdownRunState = .idle
    public private(set) var totalSeconds: TimeInterval = 0
    public private(set) var remainingSeconds: TimeInterval = 0
    public private(set) var goal: String?
    public private(set) var todoId: UUID?
    /// Started from Study › "Start study session" (Lumi `study:true`).
    public private(set) var isStudySession: Bool = false

    /// Fired once when the countdown reaches zero (after the engine returns to idle).
    public var onFinished: ((_ goal: String?, _ isStudySession: Bool) -> Void)?

    private var timer: Timer?

    public init() {}

    public var isActive: Bool { runState != .idle }

    public var isRunning: Bool {
        if case .running = runState { return true }
        return false
    }

    public var isPaused: Bool {
        if case .paused = runState { return true }
        return false
    }

    public var hasActiveTimer: Bool { timer != nil }

    public func remaining(at now: Date = Date()) -> TimeInterval {
        switch runState {
        case .idle: return 0
        case .running(let end): return max(0, end.timeIntervalSince(now))
        case .paused(let left): return left
        }
    }

    /// Ring fraction = remaining / total (Lumi drains the ring as time passes).
    public var fractionRemaining: Double {
        guard isActive, totalSeconds > 0 else { return 0 }
        return min(max(remainingSeconds / totalSeconds, 0), 1)
    }

    /// `0:00` when idle, otherwise `m:ss` of the remaining time rounded up (Lumi `nA(Math.ceil(m))`).
    public var formattedRemaining: String {
        guard isActive else { return "0:00" }
        return FocusTimeFormat.clock(remainingSeconds.rounded(.up))
    }

    /// Dial caption: `Pick a time` / `Running` / `Paused`.
    public func statusText(isID: Bool) -> String {
        switch runState {
        case .idle: return isID ? "Pilih waktu" : "Pick a time"
        case .running: return isID ? "Berjalan" : "Running"
        case .paused: return isID ? "Dijeda" : "Paused"
        }
    }

    /// Manual entry → seconds (digits only, clamped like Lumi: min ≤ 999, sec ≤ 59, total ≤ 99 h).
    public static func manualTotalSeconds(minutesText: String, secondsText: String) -> TimeInterval {
        let mins = min(Int(digitsOnly(minutesText, maxLength: 3)) ?? 0, maxManualMinutes)
        let secs = min(Int(digitsOnly(secondsText, maxLength: 3)) ?? 0, maxManualSeconds)
        return min(TimeInterval(mins * 60 + secs), maxTotalSeconds)
    }

    public static func digitsOnly(_ text: String, maxLength: Int) -> String {
        String(text.filter(\.isNumber).prefix(maxLength))
    }

    @discardableResult
    public func start(
        seconds: TimeInterval,
        goal: String? = nil,
        todoId: UUID? = nil,
        isStudySession: Bool = false,
        now: Date = Date()
    ) -> Bool {
        let total = min(max(0, seconds), Self.maxTotalSeconds)
        guard total > 0 else { return false }
        let trimmed = goal?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.goal = (trimmed?.isEmpty == false) ? String(trimmed!.prefix(80)) : nil
        self.todoId = todoId
        self.isStudySession = isStudySession
        totalSeconds = total
        remainingSeconds = total
        runState = .running(endDate: now.addingTimeInterval(total))
        scheduleTimer()
        return true
    }

    public func pause(now: Date = Date()) {
        guard case .running(let end) = runState else { return }
        stopTimer()
        let left = max(0, end.timeIntervalSince(now))
        remainingSeconds = left
        runState = .paused(remaining: left)
    }

    public func resume(now: Date = Date()) {
        guard case .paused(let left) = runState else { return }
        runState = .running(endDate: now.addingTimeInterval(max(0.5, left)))
        remainingSeconds = left
        scheduleTimer()
    }

    /// Lumi `Cancel`: back to the idle dial.
    public func cancel() {
        stopTimer()
        runState = .idle
        totalSeconds = 0
        remainingSeconds = 0
        goal = nil
        todoId = nil
        isStudySession = false
    }

    /// Advances the clock; exposed for deterministic tests.
    public func tick(now: Date = Date()) {
        guard case .running(let end) = runState else {
            stopTimer()
            return
        }
        let left = max(0, end.timeIntervalSince(now))
        remainingSeconds = left
        if left <= 0.05 {
            let finishedGoal = goal
            let wasStudy = isStudySession
            cancel()
            onFinished?(finishedGoal, wasStudy)
        }
    }

    private func scheduleTimer() {
        stopTimer()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

// MARK: - Stopwatch

/// Lumi `OP` stopwatch: `Start/Stop`, `Lap/Reset`, laps newest first, `m:ss.cc`.
/// Stores only dates (no repeating timer). A single one-shot timer enforces Lumi's 4 h auto-stop.
@MainActor
@Observable
public final class StopwatchEngine {
    /// Lumi stops counting after 4 h and logs "Logged {h}h of study".
    public static let autoStopSeconds: TimeInterval = 4 * 3600

    public private(set) var isRunning: Bool = false
    public private(set) var startedAt: Date?
    /// Accumulated seconds from previous running segments (Lumi `base`).
    public private(set) var baseSeconds: TimeInterval = 0
    /// Cumulative lap marks, newest first (Lumi `laps`).
    public private(set) var laps: [TimeInterval] = []
    public private(set) var lastStoppedAt: Date?

    public var onAutoStopped: (() -> Void)?

    private var autoStopTimer: Timer?
    private var autoStopThreshold: TimeInterval = StopwatchEngine.autoStopSeconds

    public init() {}

    public var hasActiveTimer: Bool { autoStopTimer != nil }

    public func elapsed(at now: Date = Date()) -> TimeInterval {
        guard isRunning, let startedAt else { return baseSeconds }
        return baseSeconds + max(0, now.timeIntervalSince(startedAt))
    }

    public func isPristine(at now: Date = Date()) -> Bool {
        !isRunning && elapsed(at: now) == 0
    }

    public func start(now: Date = Date()) {
        guard !isRunning else { return }
        isRunning = true
        startedAt = now
        scheduleAutoStop(now: now)
    }

    public func stop(now: Date = Date()) {
        guard isRunning else { return }
        baseSeconds = elapsed(at: now)
        isRunning = false
        startedAt = nil
        lastStoppedAt = now
        cancelAutoStop()
    }

    public func lap(now: Date = Date()) {
        guard isRunning else { return }
        laps.insert(elapsed(at: now), at: 0)
    }

    public func reset() {
        cancelAutoStop()
        isRunning = false
        startedAt = nil
        baseSeconds = 0
        laps = []
        lastStoppedAt = nil
        autoStopThreshold = Self.autoStopSeconds
    }

    /// Rows for `Lap {n}` with split durations (lap − previous lap), newest first.
    public var lapRows: [(number: Int, split: TimeInterval)] {
        laps.enumerated().map { idx, mark in
            let older = idx + 1 < laps.count ? laps[idx + 1] : 0
            return (laps.count - idx, mark - older)
        }
    }

    /// Exposed for tests: fires the auto-stop once cumulative elapsed time reaches the 4 h threshold.
    public func checkAutoStop(now: Date = Date()) {
        guard isRunning, let startedAt, elapsed(at: now) >= autoStopThreshold else { return }
        let remainingBeforeCap = max(0, autoStopThreshold - baseSeconds)
        let cappedNow = min(now, startedAt.addingTimeInterval(remainingBeforeCap))
        stop(now: cappedNow)
        autoStopThreshold += Self.autoStopSeconds
        onAutoStopped?()
    }

    private func scheduleAutoStop(now: Date) {
        cancelAutoStop()
        let remaining = max(1, autoStopThreshold - baseSeconds)
        let t = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkAutoStop() }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        autoStopTimer = t
    }

    private func cancelAutoStop() {
        autoStopTimer?.invalidate()
        autoStopTimer = nil
    }
}
