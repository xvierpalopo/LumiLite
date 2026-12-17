import Foundation
import Observation

// MARK: - Live username availability (debounced)

public enum UsernameAvailability: Equatable, Sendable {
    case idle
    case invalid(String)
    case checking
    case available
    case taken
    /// Same as the user's current handle, nothing to check.
    case unchanged
    case failed(String)

    public var allowsSave: Bool {
        switch self {
        case .available, .unchanged, .failed: return true // final validation still runs on Save
        default: return false
        }
    }
}

/// Debounces typing (~450 ms) and asks the server whether a handle is free. Only the last query counts.
@MainActor
@Observable
public final class UsernameAvailabilityChecker {
    public nonisolated static let defaultDebounce: TimeInterval = 0.45

    public private(set) var state: UsernameAvailability = .idle
    public private(set) var lookupCount = 0

    private let debounce: TimeInterval
    private let isTaken: @Sendable (String) async throws -> Bool
    private var task: Task<Void, Never>?
    private var current: String = ""

    public init(debounce: TimeInterval = UsernameAvailabilityChecker.defaultDebounce, isTaken: @escaping @Sendable (String) async throws -> Bool) {
        self.debounce = debounce
        self.isTaken = isTaken
    }

    public func update(_ raw: String, currentUsername: String?) {
        task?.cancel()
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        current = name
        if name.isEmpty { state = .idle; return }
        if let problem = SocialCoordinatorUsernameRule.problem(name) { state = .invalid(problem); return }
        if let currentUsername, currentUsername.caseInsensitiveCompare(name) == .orderedSame { state = .unchanged; return }
        state = .checking
        let delay = debounce
        task = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.current == name else { return }
            self.lookupCount += 1
            do {
                let taken = try await self.isTaken(name)
                guard !Task.isCancelled, self.current == name else { return }
                self.state = taken ? .taken : .available
            } catch {
                guard !Task.isCancelled, self.current == name else { return }
                self.state = .failed("Couldn't check right now")
            }
        }
    }

    public func cancel() {
        task?.cancel()
        task = nil
    }
}

/// Lumi's handle rule, shared by Setup Profile, Edit Profile and the live checker.
public enum SocialCoordinatorUsernameRule {
    public static func problem(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count < 3 { return "Username needs at least 3 characters." }
        if name.count > 20 { return "Username can be at most 20 characters." }
        if name.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) == nil { return "Use only letters, numbers or _." }
        return nil
    }
}

// MARK: - 60 s fallback refresh (Lumi `setInterval(N, 6e4)` next to realtime)

/// Runs `onFire` every 60 s while signed in and awake. A realtime event pushes the next fire 60 s out,
/// so a healthy socket means the poll almost never runs. Sleep, screen lock and sign-out stop it.
@MainActor
public final class FriendsRefreshPoller {
    public nonisolated static let interval: TimeInterval = 60

    public private(set) var fireCount = 0
    public var isRunning: Bool { timer != nil }
    public var nextFireDate: Date? { timer?.fireDate }

    private let interval: TimeInterval
    private let onFire: @MainActor () -> Void
    private var timer: Timer?
    private var wantsToRun = false
    private var isAsleep = false

    public init(interval: TimeInterval = FriendsRefreshPoller.interval, onFire: @escaping @MainActor () -> Void) {
        self.interval = interval
        self.onFire = onFire
    }

    public func start() {
        wantsToRun = true
        schedule()
    }

    public func stop() {
        wantsToRun = false
        invalidate()
    }

    public func systemWillSleep() {
        isAsleep = true
        invalidate()
    }

    public func systemDidWake() {
        isAsleep = false
        schedule()
    }

    /// Realtime already delivered fresh data: restart the countdown.
    public func noteRealtimeActivity() {
        guard timer != nil else { return }
        schedule()
    }

    /// Test hook / manual tick.
    public func fireNow() {
        guard wantsToRun, !isAsleep else { return }
        fireCount += 1
        onFire()
    }

    private func schedule() {
        invalidate()
        guard wantsToRun, !isAsleep else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.fireNow() }
        }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func invalidate() {
        timer?.invalidate()
        timer = nil
    }
}
