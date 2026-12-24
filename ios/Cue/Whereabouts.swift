import CoreLocation
import Observation

/// Where the phone roughly is, for when the sun rises and sets. Looked up when the app is opened, and kept on the phone,
/// also once it may not look any more.
@MainActor @Observable
final class Whereabouts: NSObject, CLLocationManagerDelegate {
    static let shared = Whereabouts()
    private(set) var status = CLAuthorizationStatus.notDetermined
    /// Off for the whole phone, and then for every app.
    private(set) var isOffForAll = false
    @ObservationIgnored private let manager = CLLocationManager()

    var isOn: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        status = manager.authorizationStatus
    }

    /// Only when they press for it. The phone asks them once: after that it is up to its Settings.
    func ask() { manager.requestWhenInUseAuthorization() }

    func look() {
        status = manager.authorizationStatus
        // It may take a moment to know, which the page should not wait for.
        Task { isOffForAll = await Task.detached { !CLLocationManager.locationServicesEnabled() }.value }
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: break
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let at = locations.last?.coordinate else { return }
        let place = Place(latitude: at.latitude, longitude: at.longitude, zone: .current)
        MainActor.assumeIsolated { Store.shared.place = place }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { MainActor.assumeIsolated { look() } }

    /// The last known place stands.
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
