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
    private var isStarted = false
    private var deliveredProactiveAlertKeys: Set<String> = []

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

        Task { [weak self] in
            await self?.refresh(force: true)
        }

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
        refreshTimer?.invalidate()
        refreshTimer = nil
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
            errorMessage = "Unable to fetch forecast right now."
            return
        }

        let merged = RainEnsembleEngine.merge(openMeteoSlots: om.slots, bmkgSlots: bmkgSlots)
        let windows = RainEnsembleEngine.detectRainWindows(from: merged)
        let nextClass = upcomingClassProvider?()
        let alert = RainEnsembleEngine.buildAlert(
            windows: windows,
            now: Date(),
            upcomingClassName: nextClass?.name,
            upcomingClassStart: nextClass?.start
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
        latestProactiveAlert = triggered.first
        for alert in triggered {
            onProactiveWeatherAlert?(alert)
        }
        return triggered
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
    }
}
