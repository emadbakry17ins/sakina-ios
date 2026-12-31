import CoreLocation
import UIKit

/// Compass heading for the page's qibla arrow. It owns its own location
/// manager so the existing location flow is never touched.
final class QiblaCompass: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var active = false
    var onUpdate: ([String: Any]) -> Void = { _ in }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 1000
        manager.headingFilter = 1
        NotificationCenter.default.addObserver(
            self, selector: #selector(background),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    func start() {
        guard CLLocationManager.headingAvailable() else {
            onUpdate(["error": "unavailable"]); return
        }
        active = true
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            begin()
        }
    }

    func stop() {
        active = false
        manager.stopUpdatingHeading()
        manager.stopUpdatingLocation()
    }

    @objc private func background() { stop() }

    private func begin() {
        guard active else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            // Location updates are what make trueHeading valid.
            manager.startUpdatingLocation()
            manager.startUpdatingHeading()
        case .notDetermined:
            break
        default:
            stop()
            onUpdate(["error": "permission"])
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        begin()
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateHeading newHeading: CLHeading) {
        guard active, newHeading.trueHeading >= 0,
              newHeading.headingAccuracy >= 0 else { return }
        onUpdate(["heading": newHeading.trueHeading,
                  "accuracy": newHeading.headingAccuracy])
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateLocations locations: [CLLocation]) {}

    func locationManager(_ manager: CLLocationManager,
                         didFailWithError error: Error) {}
}
