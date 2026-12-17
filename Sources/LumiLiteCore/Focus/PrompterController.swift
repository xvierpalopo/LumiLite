import Foundation
import Observation

/// Supplies frame callbacks (a display link in the app, a fake in tests).
/// `start` must be idempotent-safe to call only when stopped; `stop` must release every callback.
@MainActor
public protocol PrompterFrameDriver: AnyObject {
    var isRunning: Bool { get }
    func start(_ onFrame: @escaping @MainActor (_ timestamp: TimeInterval) -> Void)
    func stop()
}

public enum PrompterState: Equatable, Sendable {
    case idle
    case playing
    case paused
    case finished
}

/// Teleprompter state machine. The scroll loop only runs while `state == .playing` **and**
/// the prompter is on screen; every other state holds zero timers and zero frame callbacks.
@MainActor
@Observable
public final class PrompterController {
    public nonisolated static let scriptKey = "di.prompter"
    public nonisolated static let speedRange = 1...10
    public nonisolated static let fontRange: ClosedRange<Double> = 14...56
    public nonisolated static let fontStep: Double = 4
    /// Points scrolled per second per speed step at the 24 pt reference size.
    public nonisolated static let pointsPerSpeedStep: Double = 9

    public var script: String {
        didSet {
            if script != oldValue {
                userDefaults.set(script, forKey: key)
                if state == .finished { state = .idle; offset = 0 }
            }
        }
    }
    public private(set) var speed: Int
    public private(set) var fontSize: Double
    public private(set) var isMirrored: Bool
    /// "Edit script" vs reading view.
    public var isEditing: Bool = false {
        didSet { if isEditing { pause() } }
    }

    public private(set) var state: PrompterState = .idle
    public private(set) var offset: Double = 0
    public private(set) var contentHeight: Double = 0
    public private(set) var viewportHeight: Double = 0
    public private(set) var visibleCount: Int = 0
    public var isVisible: Bool { visibleCount > 0 }

    public var frameDriver: (any PrompterFrameDriver)? {
        didSet {
            if oldValue !== frameDriver { oldValue?.stop() }
            reconcileDriver()
        }
    }

    private var lastTimestamp: TimeInterval?
    private let userDefaults: UserDefaults
    private let key: String

    public init(userDefaults: UserDefaults = .standard, key: String = PrompterController.scriptKey) {
        self.userDefaults = userDefaults
        self.key = key
        self.script = userDefaults.string(forKey: key) ?? ""
        let storedSpeed = userDefaults.integer(forKey: key + ".speed")
        self.speed = Self.speedRange.contains(storedSpeed) ? storedSpeed : 3
        let storedFont = userDefaults.double(forKey: key + ".font")
        self.fontSize = Self.fontRange.contains(storedFont) ? storedFont : 26
        self.isMirrored = userDefaults.bool(forKey: key + ".mirror")
    }

    // MARK: Derived

    /// "{n} words".
    public var wordCount: Int {
        script.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var isPlaying: Bool { state == .playing }

    public var pointsPerSecond: Double {
        Double(speed) * Self.pointsPerSpeedStep * (fontSize / 24)
    }

    /// Scroll position where the last line has passed the reading line.
    public var maxOffset: Double { max(0, contentHeight - viewportHeight * 0.35) }

    public var progress: Double {
        maxOffset > 0 ? min(1, offset / maxOffset) : 0
    }

    /// Remaining reading time at the current speed.
    public var remainingSeconds: Double {
        pointsPerSecond > 0 ? max(0, maxOffset - offset) / pointsPerSecond : 0
    }

    public var hasScript: Bool { !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // MARK: Transport

    public func play() {
        guard hasScript else { return }
        if state == .finished { offset = 0 }
        isEditing = false
        state = .playing
        lastTimestamp = nil
        reconcileDriver()
    }

    public func pause() {
        guard state == .playing else { return }
        state = .paused
        reconcileDriver()
    }

    public func togglePlay() {
        state == .playing ? pause() : play()
    }

    /// Back to the top, stopped.
    public func reset() {
        state = .idle
        offset = 0
        reconcileDriver()
    }

    public func faster() { setSpeed(speed + 1) }
    public func slower() { setSpeed(speed - 1) }

    public func setSpeed(_ value: Int) {
        let clamped = min(max(value, Self.speedRange.lowerBound), Self.speedRange.upperBound)
        guard clamped != speed else { return }
        speed = clamped
        userDefaults.set(clamped, forKey: key + ".speed")
    }

    public func largerText() { setFontSize(fontSize + Self.fontStep) }
    public func smallerText() { setFontSize(fontSize - Self.fontStep) }

    public func setFontSize(_ value: Double) {
        let clamped = min(max(value, Self.fontRange.lowerBound), Self.fontRange.upperBound)
        guard clamped != fontSize else { return }
        fontSize = clamped
        userDefaults.set(clamped, forKey: key + ".font")
    }

    public func toggleMirror() {
        isMirrored.toggle()
        userDefaults.set(isMirrored, forKey: key + ".mirror")
    }

    /// Manual scroll (wheel/drag) while paused or idle.
    public func scrub(by delta: Double) {
        offset = min(max(0, offset + delta), maxOffset)
        if state == .finished && offset < maxOffset { state = .paused }
    }

    // MARK: Visibility & geometry

    /// Reference-counted visibility for overlapping surfaces (e.g. inline ↔ fullscreen).
    public func beginVisible() {
        let wasVisible = isVisible
        visibleCount += 1
        if !wasVisible {
            reconcileDriver()
        }
    }

    /// Releases one visibility reference; pauses playback and stops the driver only when count reaches 0.
    public func endVisible() {
        guard visibleCount > 0 else { return }
        visibleCount -= 1
        if !isVisible {
            if state == .playing { state = .paused }
            reconcileDriver()
        }
    }

    /// Called on appear/disappear of the prompter page or its window. Hiding pauses playback.
    public func setVisible(_ visible: Bool) {
        if visible {
            beginVisible()
        } else {
            endVisible()
        }
    }

    public func updateGeometry(contentHeight: Double, viewportHeight: Double) {
        self.contentHeight = max(0, contentHeight)
        self.viewportHeight = max(0, viewportHeight)
        offset = min(offset, maxOffset)
    }

    // MARK: Frame step

    /// Advances by the elapsed time since the previous frame (clamped so a stall never jumps).
    public func handleFrame(timestamp: TimeInterval) {
        guard state == .playing else {
            reconcileDriver()
            return
        }
        defer { lastTimestamp = timestamp }
        guard let last = lastTimestamp else { return }
        let dt = min(max(timestamp - last, 0), 0.1)
        advance(by: dt)
    }

    /// Pure step used by `handleFrame` and tests.
    public func advance(by dt: TimeInterval) {
        // Not measured yet: wait for layout instead of "finishing" an empty page.
        guard state == .playing, contentHeight > 0 else { return }
        offset = min(offset + pointsPerSecond * dt, maxOffset)
        if offset >= maxOffset {
            state = .finished
            reconcileDriver()
        }
    }

    // MARK: Driver lifecycle

    private var shouldRun: Bool { state == .playing && isVisible }

    private func reconcileDriver() {
        guard let driver = frameDriver else { return }
        if shouldRun {
            guard !driver.isRunning else { return }
            lastTimestamp = nil
            driver.start { [weak self] ts in self?.handleFrame(timestamp: ts) }
        } else if driver.isRunning {
            driver.stop()
            lastTimestamp = nil
        }
    }
}
