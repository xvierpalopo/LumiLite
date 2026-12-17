import Foundation
import Observation

@MainActor
@Observable
public final class WeatherMonitor {
    public private(set) var snapshot: WeatherSnapshot?
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public var upcomingClassProvider: (() -> (name: String, start: Date)?)?

    public var proactiveAlertsEnabled: Bool = true
    public var alertLanguage: AppLanguage = .id
    public private(set) var latestProactiveAlert: ProactiveWeatherAlert?
    public private(set) var activeProactiveAlerts: [ProactiveWeatherAlert] = []
    public var onProactiveWeatherAlert: ((ProactiveWeatherAlert) -> Void)?

    private let locationProvider: LocationProvider
    private let bmkgClient: BMKGClient
    private let openMeteoClient: OpenMeteoClient
    private var refreshTimer: Timer?
    private var initialRefreshTask: Task<Void, Never>?
    private var isStarted = false
    private var deliveredProactiveAlertKeys: Set<String> = []
    private var pendingAlertQueue: [ProactiveWeatherAlert] = []
    private var alertDrainTask: Task<Void, Never>?
    /// Spacing between queued proactive alerts so simultaneous alerts do not overwrite each other.
    public var alertQueueSpacingNanoseconds: UInt64 = 3_600_000_000

    public var isMonitoring: Bool { isStarted }
    public var queuedAlertCount: Int { pendingAlertQueue.count }

    private let refreshInterval: TimeInterval = 30 * 60 // 30 minutes power-saving interval
    private let cacheWindow: TimeInterval = 20 * 60 // 20 minutes weather cache

    public init(
        locationProvider: LocationProvider? = nil,
        bmkgClient: BMKGClient = BMKGClient(),
        openMeteoClient: OpenMeteoClient = OpenMeteoClient()
    ) {
        self.locationProvider = locationProvider ?? LocationProvider()
        self.bmkgClient = bmkgClient
        self.openMeteoClient = openMeteoClient
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        initialRefreshTask?.cancel()
        let forceInitial = (snapshot == nil)
        initialRefreshTask = Task { @MainActor [weak self] in
            await self?.refresh(force: forceInitial)
        }

        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refresh(force: false)
            }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        initialRefreshTask?.cancel()
        initialRefreshTask = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        alertDrainTask?.cancel()
        alertDrainTask = nil
    }

    public func refresh(force: Bool = false) async {
        if !force, let existing = snapshot, Date().timeIntervalSince(existing.updatedAt) < cacheWindow {
            return
        }
        guard !isLoading else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let location = await locationProvider.fetchCurrentLocation()
        async let openMeteoTask = openMeteoClient.fetchForecast(latitude: location.latitude, longitude: location.longitude)
        async let placeTask = bmkgClient.resolveADM4(latitude: location.latitude, longitude: location.longitude)

        let openMeteoResult = await openMeteoTask
        let bmkgPlace = await placeTask

        var bmkgSlots: [BMKGForecastSlot] = []
        if let place = bmkgPlace {
            bmkgSlots = await bmkgClient.fetchForecast(adm4Code: place.adm4Code)
        }

        guard let om = openMeteoResult else {
            errorMessage = alertLanguage == .id
                ? "Tidak dapat memuat prakiraan cuaca saat ini."
                : "Unable to fetch forecast right now."
            return
        }

        let merged = RainEnsembleEngine.merge(openMeteoSlots: om.slots, bmkgSlots: bmkgSlots)
        let windows = RainEnsembleEngine.detectRainWindows(from: merged)
        let nextClass = upcomingClassProvider?()
        let alert = RainEnsembleEngine.buildAlert(
            windows: windows,
            now: Date(),
            upcomingClassName: nextClass?.name,
            upcomingClassStart: nextClass?.start,
            language: alertLanguage,
            utcOffsetSeconds: om.utcOffsetSeconds
        )

        var sources = ["Open-Meteo (\(om.modelCount) models)"]
        if let desa = bmkgPlace?.desa {
            sources.insert("BMKG (\(desa))", at: 0)
        }

        let safeNowIndex = om.hourly.isEmpty ? 0 : min(max(om.nowHourIndex, 0), om.hourly.count - 1)
        let boundaries = om.dayBoundaries.isEmpty
            ? WeatherDayBoundaryBuilder.buildBoundaries(
                hourly: om.hourly,
                nowIndex: safeNowIndex,
                utcOffsetSeconds: om.utcOffsetSeconds
            )
            : om.dayBoundaries

        let newSnapshot = WeatherSnapshot(
            location: location,
            bmkgAreaName: bmkgPlace?.desa,
            current: om.current,
            hourly: om.hourly,
            daily: om.daily,
            nowHourIndex: safeNowIndex,
            dayBoundaries: boundaries,
            utcOffsetSeconds: om.utcOffsetSeconds,
            slots: merged,
            rainWindows: windows,
            alert: alert,
            sourceNames: sources,
            updatedAt: Date()
        )
        snapshot = newSnapshot
        _ = evaluateProactiveAlerts(for: newSnapshot)
    }

    @discardableResult
    public func evaluateProactiveAlerts(
        for snapshot: WeatherSnapshot,
        now: Date = Date()
    ) -> [ProactiveWeatherAlert] {
        let triggered = ProactiveWeatherAlertEvaluator.evaluate(
            snapshot: snapshot,
            alertsEnabled: proactiveAlertsEnabled,
            deliveredKeys: deliveredProactiveAlertKeys,
            now: now,
            language: alertLanguage
        )
        guard !triggered.isEmpty else { return [] }

        for alert in triggered {
            deliveredProactiveAlertKeys.insert(alert.dedupKey)
        }
        activeProactiveAlerts = triggered
        enqueueProactiveAlerts(triggered)
        return triggered
    }

    private func enqueueProactiveAlerts(_ alerts: [ProactiveWeatherAlert]) {
        guard !alerts.isEmpty else { return }
        let wasIdle = pendingAlertQueue.isEmpty && alertDrainTask == nil
        pendingAlertQueue.append(contentsOf: alerts)
        guard wasIdle else { return }

        // Deliver the first alert immediately, then drain remaining alerts sequentially so banners never overwrite each other.
        let first = pendingAlertQueue.removeFirst()
        latestProactiveAlert = first
        onProactiveWeatherAlert?(first)

        if !pendingAlertQueue.isEmpty {
            scheduleAlertQueueDrain()
        }
    }

    private func scheduleAlertQueueDrain() {
        alertDrainTask?.cancel()
        let spacing = alertQueueSpacingNanoseconds
        alertDrainTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, !self.pendingAlertQueue.isEmpty {
                if spacing > 0 {
                    try? await Task.sleep(nanoseconds: spacing)
                }
                guard !Task.isCancelled, !self.pendingAlertQueue.isEmpty else { break }
                let next = self.pendingAlertQueue.removeFirst()
                self.latestProactiveAlert = next
                self.onProactiveWeatherAlert?(next)
            }
            self?.alertDrainTask = nil
        }
    }

    @discardableResult
    public func triggerPreviewAlert(
        _ kind: ProactiveWeatherAlertKind,
        language: AppLanguage? = nil,
        now: Date = Date()
    ) -> ProactiveWeatherAlert {
        let sample = ProactiveWeatherAlert.previewSample(
            kind: kind,
            language: language ?? alertLanguage,
            now: now,
            utcOffsetSeconds: snapshot?.utcOffsetSeconds ?? TimeZone.current.secondsFromGMT()
        )
        latestProactiveAlert = sample
        onProactiveWeatherAlert?(sample)
        return sample
    }

    public func resetDeliveredProactiveAlerts() {
        deliveredProactiveAlertKeys.removeAll()
        activeProactiveAlerts = []
        latestProactiveAlert = nil
        pendingAlertQueue.removeAll()
        alertDrainTask?.cancel()
        alertDrainTask = nil
    }
}
