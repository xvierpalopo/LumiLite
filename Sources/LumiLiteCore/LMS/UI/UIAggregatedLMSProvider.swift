import AppKit
import Foundation
import Observation

// MARK: - UI Faculty Mode & Source Metadata

/// Faculty-based LMS routing mode for Universitas Indonesia students.
/// - `.fasilkom` (default): Primary LMS is SCELE (`scele.cs.ui.ac.id`) with SLCM schedule,
///   plus optional EMAS 3 toggle for MPK / cross-faculty courses.
/// - `.nonFasilkom`: Primary LMS is EMAS 3 (`emas3.ui.ac.id`),
///   plus optional SCELE toggle when needed.
public enum UIFacultyMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case fasilkom
    case nonFasilkom

    public static let defaultMode: UIFacultyMode = .fasilkom

    public var id: String { rawValue }

    public var primarySource: UILMSSource {
        switch self {
        case .fasilkom: return .scele
        case .nonFasilkom: return .emas3
        }
    }

    public var secondarySource: UILMSSource {
        switch self {
        case .fasilkom: return .emas3
        case .nonFasilkom: return .scele
        }
    }

    public var primaryLMSName: String { primarySource.displayName }
    public var secondaryLMSName: String { secondarySource.displayName }

    public var schedulePortalName: String {
        switch self {
        case .fasilkom: return "SLCM"
        case .nonFasilkom: return "SIAK NG"
        }
    }

    public var supportsSLCM: Bool {
        self == .fasilkom
    }

    public func displayName(language: AppLanguage) -> String {
        switch self {
        case .fasilkom:
            return "Fasilkom UI"
        case .nonFasilkom:
            return language == .id ? "Fakultas Lain di UI" : "Other UI Faculties"
        }
    }

    public func subtitle(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .fasilkom:
            return isID
                ? "Utama: SCELE + Jadwal SLCM · Opsional: EMAS 3 (MPK)"
                : "Primary: SCELE + SLCM Schedule · Optional: EMAS 3 (MPK)"
        case .nonFasilkom:
            return isID
                ? "Utama: EMAS 3 UI · Opsional: SCELE"
                : "Primary: EMAS 3 UI · Optional: SCELE"
        }
    }
}

public enum UILMSSource: String, Codable, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case scele
    case emas3

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .scele: return "SCELE"
        case .emas3: return "EMAS 3"
        }
    }

    public var host: String {
        switch self {
        case .scele: return "scele.cs.ui.ac.id"
        case .emas3: return "emas3.ui.ac.id"
        }
    }
}

public struct UILMSSourceStatus: Equatable, Sendable, Identifiable {
    public let source: UILMSSource
    public let isPrimary: Bool
    public let isEnabled: Bool
    public let connectionState: CampusConnectionState
    public let deadlineCount: Int
    public let lastSyncedAt: Date?
    public let lastError: String?

    public var id: UILMSSource { source }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    public init(
        source: UILMSSource,
        isPrimary: Bool,
        isEnabled: Bool,
        connectionState: CampusConnectionState,
        deadlineCount: Int,
        lastSyncedAt: Date?,
        lastError: String?
    ) {
        self.source = source
        self.isPrimary = isPrimary
        self.isEnabled = isEnabled
        self.connectionState = connectionState
        self.deadlineCount = deadlineCount
        self.lastSyncedAt = lastSyncedAt
        self.lastError = lastError
    }
}

// MARK: - UI Aggregated LMS Provider (SCELE + EMAS 3)

/// Aggregates and deduplicates `[AcademicDeadline]` across SCELE UI and EMAS 3 UI
/// according to the active `UIFacultyMode` and optional secondary source toggles.
@MainActor
@Observable
public final class UIAggregatedLMSProvider: LMSProvider {
    public static let facultyModeDefaultsKey = "lumilite.ui.facultyMode"
    public static let emas3SupplementDefaultsKey = "lumilite.ui.emas3.supplementEnabled"
    public static let sceleSupplementDefaultsKey = "lumilite.ui.scele.supplementEnabled"

    public let campus: CampusProfile = .ui
    public let scele: SceleUIProvider
    public let emas3: Emas3UIProvider

    public var facultyMode: UIFacultyMode {
        didSet {
            userDefaults.set(facultyMode.rawValue, forKey: Self.facultyModeDefaultsKey)
            recomputeAggregatedDeadlines()
        }
    }

    /// Optional EMAS 3 toggle when in `.fasilkom` mode (for MPK / cross-faculty courses).
    public var isEmas3SupplementEnabled: Bool {
        didSet {
            userDefaults.set(isEmas3SupplementEnabled, forKey: Self.emas3SupplementDefaultsKey)
            recomputeAggregatedDeadlines()
        }
    }

    /// Optional SCELE toggle when in `.nonFasilkom` mode (for cross-faculty Fasilkom courses).
    public var isSceleSupplementEnabled: Bool {
        didSet {
            userDefaults.set(isSceleSupplementEnabled, forKey: Self.sceleSupplementDefaultsKey)
            recomputeAggregatedDeadlines()
        }
    }

    public private(set) var deadlines: [AcademicDeadline] = []
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil

    public var onDeadlinesUpdated: (([AcademicDeadline]) -> Void)?

    private let userDefaults: UserDefaults
    private var syncTimer: Timer?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var isBackgroundSyncRunning = false

    private let syncInterval: TimeInterval = 45 * 60
    private let minAutoSyncAge: TimeInterval = 15 * 60

    public init(
        scele: SceleUIProvider? = nil,
        emas3: Emas3UIProvider? = nil,
        userDefaults: UserDefaults = .standard,
        defaultFacultyMode: UIFacultyMode = .fasilkom
    ) {
        self.scele = scele ?? SceleUIProvider()
        self.emas3 = emas3 ?? Emas3UIProvider()
        self.userDefaults = userDefaults

        if let storedRaw = userDefaults.string(forKey: Self.facultyModeDefaultsKey),
           let parsedMode = UIFacultyMode(rawValue: storedRaw) {
            self.facultyMode = parsedMode
        } else {
            self.facultyMode = defaultFacultyMode
        }

        if userDefaults.object(forKey: Self.emas3SupplementDefaultsKey) != nil {
            self.isEmas3SupplementEnabled = userDefaults.bool(forKey: Self.emas3SupplementDefaultsKey)
        } else {
            self.isEmas3SupplementEnabled = false
        }

        if userDefaults.object(forKey: Self.sceleSupplementDefaultsKey) != nil {
            self.isSceleSupplementEnabled = userDefaults.bool(forKey: Self.sceleSupplementDefaultsKey)
        } else {
            self.isSceleSupplementEnabled = false
        }

        self.scele.onDeadlinesUpdated = { [weak self] _ in
            self?.recomputeAggregatedDeadlines()
        }
        self.emas3.onDeadlinesUpdated = { [weak self] _ in
            self?.recomputeAggregatedDeadlines()
        }

        recomputeAggregatedDeadlines()
    }

    /// Synchronizes faculty mode and optional secondary source toggles from `LumiSettings`.
    public func applySettings(_ settings: LumiSettings) {
        let wantMode = settings.uiFacultyMode
        let wantEmas3Supp = (wantMode == .fasilkom) && settings.uiEmas3Enabled
        let wantSceleSupp = (wantMode == .nonFasilkom) && settings.uiSceleEnabled

        if facultyMode != wantMode {
            facultyMode = wantMode
        }
        if isEmas3SupplementEnabled != wantEmas3Supp {
            isEmas3SupplementEnabled = wantEmas3Supp
        }
        if isSceleSupplementEnabled != wantSceleSupp {
            isSceleSupplementEnabled = wantSceleSupp
        }
    }

    // MARK: - Active Source Computed Properties

    public var isSceleActive: Bool {
        facultyMode == .fasilkom || isSceleSupplementEnabled
    }

    public var isEmas3Active: Bool {
        facultyMode == .nonFasilkom || isEmas3SupplementEnabled
    }

    public var isSecondarySourceEnabled: Bool {
        get {
            switch facultyMode {
            case .fasilkom: return isEmas3SupplementEnabled
            case .nonFasilkom: return isSceleSupplementEnabled
            }
        }
        set {
            switch facultyMode {
            case .fasilkom: isEmas3SupplementEnabled = newValue
            case .nonFasilkom: isSceleSupplementEnabled = newValue
            }
        }
    }

    public var providerName: String {
        switch (facultyMode, isSceleActive, isEmas3Active) {
        case (.fasilkom, true, true): return "SCELE + EMAS 3"
        case (.fasilkom, true, false): return "SCELE"
        case (.nonFasilkom, true, true): return "EMAS 3 + SCELE"
        case (.nonFasilkom, false, true): return "EMAS 3"
        default: return facultyMode.primaryLMSName
        }
    }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    public var accountFullName: String? {
        switch facultyMode {
        case .fasilkom:
            return scele.accountFullName ?? (isEmas3Active ? emas3.accountFullName : nil)
        case .nonFasilkom:
            return emas3.accountFullName ?? (isSceleActive ? scele.accountFullName : nil)
        }
    }

    /// Ordered status summary for each UI LMS source (primary source first, secondary source second).
    public var sourceStatuses: [UILMSSourceStatus] {
        [
            status(for: facultyMode.primarySource),
            status(for: facultyMode.secondarySource)
        ]
    }

    public func status(for source: UILMSSource) -> UILMSSourceStatus {
        switch source {
        case .scele:
            return UILMSSourceStatus(
                source: .scele,
                isPrimary: facultyMode == .fasilkom,
                isEnabled: isSceleActive,
                connectionState: scele.connectionState,
                deadlineCount: scele.deadlines.count,
                lastSyncedAt: scele.lastSyncedAt,
                lastError: scele.lastError
            )
        case .emas3:
            return UILMSSourceStatus(
                source: .emas3,
                isPrimary: facultyMode == .nonFasilkom,
                isEnabled: isEmas3Active,
                connectionState: emas3.connectionState,
                deadlineCount: emas3.deadlines.count,
                lastSyncedAt: emas3.lastSyncedAt,
                lastError: emas3.lastError
            )
        }
    }

    public var connectionState: CampusConnectionState {
        let activeSyncing = isSyncing
            || (isSceleActive && scele.isSyncing)
            || (isEmas3Active && emas3.isSyncing)
        if activeSyncing {
            return .connecting
        }

        let orderedActive = sourceStatuses.filter(\.isEnabled)
        let connectedLabels = orderedActive.compactMap { status -> String? in
            status.isConnected ? status.source.displayName : nil
        }
        if !connectedLabels.isEmpty {
            return .connected(accountLabel: connectedLabels.joined(separator: " · "))
        }

        for status in orderedActive {
            if case .error(let msg) = status.connectionState {
                return .error(msg)
            }
        }
        return .disconnected
    }

    // MARK: - LMSProvider Protocol

    public func connect() async throws {
        var lastThrown: Error? = nil

        for status in sourceStatuses where status.isEnabled {
            do {
                switch status.source {
                case .scele:
                    try await scele.connect()
                case .emas3:
                    try await emas3.connect()
                }
            } catch {
                lastThrown = error
            }
        }

        recomputeAggregatedDeadlines()
        if !isConnected && deadlines.isEmpty, let lastThrown {
            throw lastThrown
        }
    }

    public func disconnect() async {
        stopBackgroundSync()
        await scele.disconnect()
        await emas3.disconnect()
        deadlines = []
        lastSyncedAt = nil
        lastError = nil
        onDeadlinesUpdated?([])
    }

    public func disconnect(source: UILMSSource) async {
        switch source {
        case .scele:
            await scele.disconnect()
        case .emas3:
            await emas3.disconnect()
        }
        recomputeAggregatedDeadlines()
    }

    public func fetchDeadlines() async throws -> [AcademicDeadline] {
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        var errors: [String] = []
        var succeededAtLeastOne = false

        for status in sourceStatuses where status.isEnabled {
            switch status.source {
            case .scele where scele.isConnected:
                do {
                    _ = try await scele.fetchDeadlines()
                    succeededAtLeastOne = true
                } catch {
                    errors.append("SCELE: \(error.localizedDescription)")
                }
            case .emas3 where emas3.isConnected:
                do {
                    _ = try await emas3.fetchDeadlines()
                    succeededAtLeastOne = true
                } catch {
                    errors.append("EMAS 3: \(error.localizedDescription)")
                }
            default:
                break
            }
        }

        recomputeAggregatedDeadlines()

        if !errors.isEmpty {
            let joined = errors.joined(separator: " | ")
            lastError = joined
            if !succeededAtLeastOne && deadlines.isEmpty {
                throw MoodleClientError.networkError(joined)
            }
        }
        return deadlines
    }

    public func recomputeAggregatedDeadlines() {
        let primaryDeadlines: [AcademicDeadline]
        let secondaryDeadlines: [AcademicDeadline]

        switch facultyMode {
        case .fasilkom:
            primaryDeadlines = isSceleActive ? scele.deadlines : []
            secondaryDeadlines = isEmas3Active ? emas3.deadlines : []
        case .nonFasilkom:
            primaryDeadlines = isEmas3Active ? emas3.deadlines : []
            secondaryDeadlines = isSceleActive ? scele.deadlines : []
        }

        deadlines = Self.mergeAndDeduplicate(primary: primaryDeadlines, secondary: secondaryDeadlines)

        let syncDates = [
            isSceleActive ? scele.lastSyncedAt : nil,
            isEmas3Active ? emas3.lastSyncedAt : nil
        ].compactMap { $0 }
        lastSyncedAt = syncDates.max()
        onDeadlinesUpdated?(deadlines)
    }

    // MARK: - Pure Merge & Deduplication (Unit-Testable)

    /// Merges deadlines from the primary and secondary UI LMS sources.
    /// Primary entries take precedence; exact-ID and semantic duplicates (same normalized title,
    /// same rounded due minute, and compatible course) collapse into one entry while preserving
    /// the highest submission progress and backfilling any missing `sourceURL`.
    public static func mergeAndDeduplicate(
        primary: [AcademicDeadline],
        secondary: [AcademicDeadline]
    ) -> [AcademicDeadline] {
        var result: [AcademicDeadline] = []
        var indexByID: [String: Int] = [:]

        func absorb(_ candidate: AcademicDeadline) {
            if let existingIndex = indexByID[candidate.id] {
                result[existingIndex] = mergePair(preferred: result[existingIndex], incoming: candidate)
                return
            }

            if let semanticIndex = result.firstIndex(where: { isSemanticDuplicate($0, candidate) }) {
                result[semanticIndex] = mergePair(preferred: result[semanticIndex], incoming: candidate)
                return
            }

            indexByID[candidate.id] = result.count
            result.append(candidate)
        }

        for item in primary {
            absorb(item)
        }
        for item in secondary {
            absorb(item)
        }

        return result.sorted { lhs, rhs in
            if lhs.isSubmitted != rhs.isSubmitted { return !lhs.isSubmitted }
            if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
            if lhs.title != rhs.title { return lhs.title < rhs.title }
            return lhs.id < rhs.id
        }
    }

    private static func isSemanticDuplicate(_ lhs: AcademicDeadline, _ rhs: AcademicDeadline) -> Bool {
        let lhsMinute = Int((lhs.dueDate.timeIntervalSince1970 / 60.0).rounded())
        let rhsMinute = Int((rhs.dueDate.timeIntervalSince1970 / 60.0).rounded())
        guard lhsMinute == rhsMinute else { return false }

        let lhsTitle = normalizeText(lhs.title)
        let rhsTitle = normalizeText(rhs.title)
        guard !lhsTitle.isEmpty, lhsTitle == rhsTitle else { return false }

        let lhsCode = normalizeAlphanumeric(lhs.courseCode)
        let rhsCode = normalizeAlphanumeric(rhs.courseCode)
        if !lhsCode.isEmpty && !rhsCode.isEmpty {
            return lhsCode == rhsCode
        }

        let lhsCourse = normalizeText(lhs.courseName)
        let rhsCourse = normalizeText(rhs.courseName)
        if !lhsCourse.isEmpty && !rhsCourse.isEmpty {
            return lhsCourse == rhsCourse
        }

        return true
    }

    private static func mergePair(preferred: AcademicDeadline, incoming: AcademicDeadline) -> AcademicDeadline {
        let bestStatus = statusRank(incoming.submissionStatus) > statusRank(preferred.submissionStatus)
            ? incoming.submissionStatus
            : preferred.submissionStatus

        return AcademicDeadline(
            id: preferred.id,
            campus: preferred.campus,
            courseCode: preferred.courseCode.isEmpty ? incoming.courseCode : preferred.courseCode,
            courseName: preferred.courseName.isEmpty ? incoming.courseName : preferred.courseName,
            title: preferred.title,
            dueDate: preferred.dueDate,
            submissionStatus: bestStatus,
            sourceURL: preferred.sourceURL ?? incoming.sourceURL
        )
    }

    private static func statusRank(_ status: AcademicSubmissionStatus) -> Int {
        switch status {
        case .notSubmitted: return 0
        case .draft: return 1
        case .submitted: return 2
        case .graded: return 3
        }
    }

    private static func normalizeText(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func normalizeAlphanumeric(_ raw: String) -> String {
        raw
            .lowercased()
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    // MARK: - Power-Saving Background Sync (Sleep-Aware, REST Only)

    public func syncIfConnected(force: Bool = false) async {
        guard !isSyncing else { return }
        if !force, let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < minAutoSyncAge {
            return
        }

        if isSceleActive && scele.isConnected {
            await scele.syncIfConnected(force: force)
        }
        if isEmas3Active && emas3.isConnected && emas3.activeAuthMode == .restToken {
            await emas3.syncIfConnected(force: force)
        }
        recomputeAggregatedDeadlines()
    }

    public func startBackgroundSync() {
        guard !isBackgroundSyncRunning else { return }
        isBackgroundSyncRunning = true

        Task { [weak self] in
            await self?.syncIfConnected(force: false)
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
                await self.syncIfConnected(force: false)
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
                await self?.syncIfConnected(force: false)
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
