import CoreLocation
import Foundation

/// One-shot location lookup. Coordinates are rounded (~1 km) and stored in Preferences;
/// location services are not used again until the user presses "Update location".
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var completion: ((Result<CLLocationCoordinate2D, Error>) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func requestOnce(_ completion: @escaping (Result<CLLocationCoordinate2D, Error>) -> Void) {
        self.completion = completion
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: finish(.failure(LocationError.denied))
        default: manager.requestLocation()
        }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        let c = completion
        completion = nil
        c?(result)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard completion != nil else { return }
            switch manager.authorizationStatus {
            case .authorized, .authorizedAlways: manager.requestLocation()
            case .denied, .restricted: finish(.failure(LocationError.denied))
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let c = locations.last?.coordinate else { return }
            finish(.success(CLLocationCoordinate2D(latitude: (c.latitude * 100).rounded() / 100,
                                                   longitude: (c.longitude * 100).rounded() / 100)))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(.failure(error)) }
    }

    enum LocationError: LocalizedError {
        case denied
        var errorDescription: String? {
            "Location access denied. Enable it in System Settings → Privacy & Security → Location Services, or enter coordinates manually."
        }
    }
}
