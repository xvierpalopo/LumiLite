import CoreLocation
import Foundation

@MainActor
public final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<WeatherLocation, Never>?
    private var timeoutTask: Task<Void, Never>?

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
            self.continuation = continuation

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

    private func finish(with location: WeatherLocation) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(returning: location)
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
            guard let self, self.continuation != nil else { return }
            if status == .denied || status == .restricted {
                self.finish(with: .defaultUIDepok)
            } else if status == .authorizedAlways || status == .authorized {
                manager.requestLocation()
            }
        }
    }
}
