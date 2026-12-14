import AppKit
import Foundation
import Observation

/// Aggregates ITB LMS deadlines from Edunex (`EdunexITBProvider`) and/or
/// Microsoft Teams (`TeamsAssignmentsProvider`) according to independent user toggles.
@MainActor
@Observable
public final class ITBAggregatedLMSProvider: LMSProvider {
    public static let edunexEnabledDefaultsKey = "lumilite.itb.edunex.enabled"

    public let campus: CampusProfile
    public let campusID: String = "itb"
    public var providerName: String { "ITB LMS" }

    public let edunex: EdunexITBProvider
    public let teams: TeamsAssignmentsProvider

    public var isEdunexEnabled: Bool {
        didSet {
            userDefaults.set(isEdunexEnabled, forKey: Self.edunexEnabledDefaultsKey)
            recomputeAggregatedDeadlines()
        }
    }

    public var isTeamsEnabled: Bool {
        get { teams.isEnabled }
        set {
            teams.isEnabled = newValue
            recomputeAggregatedDeadlines()
        }
    }

    public private(set) var deadlines: [AcademicDeadline] = []
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil

    public var onDeadlinesUpdated: (([AcademicDeadline]) -> Void)?

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    public var accountFullName: String? {
        edunex.accountFullName
    }

    private let userDefaults: UserDefaults
    private var syncTimer: Timer?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var isBackgroundSyncRunning = false
    private let syncInterval: TimeInterval = 45 * 60
    private let minAutoSyncAge: TimeInterval = 15 * 60

    public init(
        campus: CampusProfile = CampusIDResolver.itbCampusProfileFallback,
        edunex: EdunexITBProvider? = nil,
        teams: TeamsAssignmentsProvider? = nil,
        userDefaults: UserDefaults = .standard
    ) {
        self.campus = campus
        self.edunex = edunex ?? EdunexITBProvider(campus: campus)
        self.teams = teams ?? TeamsAssignmentsProvider(campus: campus, userDefaults: userDefaults)
        self.userDefaults = userDefaults

        if userDefaults.object(forKey: Self.edunexEnabledDefaultsKey) != nil {
            self.isEdunexEnabled = userDefaults.bool(forKey: Self.edunexEnabledDefaultsKey)
        } else {
            self.isEdunexEnabled = true
        }
        recomputeAggregatedDeadlines()
    }

    public var connectionState: CampusConnectionState {
        if isSyncing || edunex.isSyncing || teams.isSyncing {
            return .connecting
        }

        var labels: [String] = []
        if isEdunexEnabled, case .connected = edunex.connectionState {
            labels.append("Edunex")
        }
        if isTeamsEnabled, case .connected = teams.connectionState {
            labels.append("Teams")
        }
        if !labels.isEmpty {
            return .connected(accountLabel: labels.joined(separator: " · "))
        }

        if isEdunexEnabled, case .error(let msg) = edunex.connectionState {
            return .error(msg)
        }
        if isTeamsEnabled, case .error(let msg) = teams.connectionState {
            return .error(msg)
        }
        return .disconnected
    }

    // MARK: - LMSProvider

    public func connect() async throws {
        var lastThrown: Error? = nil
        if isEdunexEnabled {
            do {
                try await edunex.connect()
            } catch {
                lastThrown = error
            }
        }
        if isTeamsEnabled {
            do {
                try await teams.connect()
            } catch {
                lastThrown = error
            }
        }
        recomputeAggregatedDeadlines()
        if deadlines.isEmpty, let lastThrown {
            throw lastThrown
        }
    }

    public func disconnect() async {
        stopBackgroundSync()
        await edunex.disconnect()
        await teams.disconnect()
        deadlines = []
        lastSyncedAt = nil
        lastError = nil
        onDeadlinesUpdated?([])
    }

    public func fetchDeadlines() async throws -> [AcademicDeadline] {
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        var errors: [String] = []
        var succeededAtLeastOne = false

        if isEdunexEnabled && edunex.isConnected {
            do {
                _ = try await edunex.fetchDeadlines()
                succeededAtLeastOne = true
            } catch {
                errors.append("Edunex: \(error.localizedDescription)")
            }
        }

        if isTeamsEnabled {
            do {
                _ = try await teams.fetchDeadlines()
                succeededAtLeastOne = true
            } catch {
                errors.append("Teams: \(error.localizedDescription)")
            }
        }

        recomputeAggregatedDeadlines()

        if !errors.isEmpty {
            lastError = errors.joined(separator: " | ")
            if !succeededAtLeastOne && deadlines.isEmpty {
                throw EdunexClientError.networkError(lastError ?? "Unable to sync ITB sources.")
            }
        }
        return deadlines
    }

    public func recomputeAggregatedDeadlines() {
        var byId: [String: AcademicDeadline] = [:]
        if isEdunexEnabled {
            for item in edunex.deadlines {
                byId[item.id] = item
            }
        }
        if isTeamsEnabled {
            for item in teams.deadlines {
                byId[item.id] = item
            }
        }

        deadlines = byId.values.sorted { lhs, rhs in
            if lhs.isSubmitted != rhs.isSubmitted { return !lhs.isSubmitted }
            if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
            return lhs.title < rhs.title
        }

        let dates = [
            isEdunexEnabled ? edunex.lastSyncedAt : nil,
            isTeamsEnabled ? teams.lastSyncedAt : nil
        ].compactMap { $0 }
        lastSyncedAt = dates.max()
        onDeadlinesUpdated?(deadlines)
    }

    // MARK: - Power-Saving Background Sync (Edunex REST only, never spawns background WebView)

    public func syncEdunexIfConnected(force: Bool = false) async {
        guard isEdunexEnabled, edunex.isConnected, !isSyncing, !edunex.isSyncing else { return }
        if !force, let synced = edunex.lastSyncedAt, Date().timeIntervalSince(synced) < minAutoSyncAge {
            return
        }
        _ = try? await edunex.fetchDeadlines()
        recomputeAggregatedDeadlines()
    }

    public func startBackgroundSync() {
        guard !isBackgroundSyncRunning else { return }
        isBackgroundSyncRunning = true

        if isEdunexEnabled && edunex.isConnected {
            Task { [weak self] in
                await self?.syncEdunexIfConnected(force: false)
            }
        }

        scheduleTimer()

        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.invalidateTimer()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isBackgroundSyncRunning else { return }
                self.scheduleTimer()
                await self.syncEdunexIfConnected(force: false)
            }
        }
    }

    public func stopBackgroundSync() {
        guard isBackgroundSyncRunning else { return }
        isBackgroundSyncRunning = false
        invalidateTimer()

        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    private func scheduleTimer() {
        invalidateTimer()
        let timer = Timer(timeInterval: syncInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.syncEdunexIfConnected(force: false)
            }
        }
        timer.tolerance = 120
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    private func invalidateTimer() {
        syncTimer?.invalidate()
        syncTimer = nil
    }
}
