import CoreLocation
import Foundation

@MainActor
public final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuations: [CheckedContinuation<WeatherLocation, Never>] = []
    private var timeoutTask: Task<Void, Never>?

    public var pendingContinuationCount: Int { continuations.count }

    public override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    public func fetchCurrentLocation() async -> WeatherLocation {
        guard CLLocationManager.locationServicesEnabled() else {
            return .defaultUIDepok
        }

        let status = manager.authorizationStatus
        if status == .denied || status == .restricted {
            return .defaultUIDepok
        }

        if let recent = manager.location,
           abs(recent.timestamp.timeIntervalSinceNow) < 1800 {
            return WeatherLocation(
                latitude: recent.coordinate.latitude,
                longitude: recent.coordinate.longitude,
                label: "Current Location",
                isDefaultFallback: false
            )
        }

        return await withCheckedContinuation { continuation in
            let isFirstWaiter = continuations.isEmpty
            continuations.append(continuation)
            guard isFirstWaiter else { return }

            if status == .notDetermined {
                manager.requestWhenInUseAuthorization()
            }
            manager.requestLocation()

            timeoutTask?.cancel()
            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(with: .defaultUIDepok)
            }
        }
    }

    /// Exposed for deterministic concurrency tests without triggering CoreLocation TCC prompts.
    public func _testEnqueueRequest(timeoutNanoseconds: UInt64 = 5_000_000_000) async -> WeatherLocation {
        await withCheckedContinuation { continuation in
            let isFirstWaiter = continuations.isEmpty
            continuations.append(continuation)
            guard isFirstWaiter else { return }

            timeoutTask?.cancel()
            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                guard !Task.isCancelled else { return }
                self?.finish(with: .defaultUIDepok)
            }
        }
    }

    /// Completes all coalesced pending continuations with `location` (for deterministic tests).
    public func _testCompletePending(with location: WeatherLocation) {
        finish(with: location)
    }

    private func finish(with location: WeatherLocation) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard !continuations.isEmpty else { return }
        let waiters = continuations
        continuations.removeAll()
        for cont in waiters {
            cont.resume(returning: location)
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let resolved = WeatherLocation(
            latitude: loc.coordinate.latitude,
            longitude: loc.coordinate.longitude,
            label: "Current Location",
            isDefaultFallback: false
        )
        Task { @MainActor [weak self] in
            self?.finish(with: resolved)
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.finish(with: .defaultUIDepok)
        }
    }

    public nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self, !self.continuations.isEmpty else { return }
            if status == .denied || status == .restricted {
                self.finish(with: .defaultUIDepok)
            } else if status == .authorizedAlways || status == .authorized {
                manager.requestLocation()
            }
        }
    }
}
