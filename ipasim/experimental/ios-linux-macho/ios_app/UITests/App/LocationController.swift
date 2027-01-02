import CoreLocation
import UIKit

/// With --watch-location, show only what Core Location delivered to the app.
final class LocationController: ColumnController, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var position: UILabel!
    private var motion: UILabel!

    override func viewDidLoad() {
        super.viewDidLoad()
        position = label("Waiting for a fix", "position")
        motion = label("No motion", "motion")
        manager.delegate = self
        manager.requestWhenInUseAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
        case .denied, .restricted: position.text = "Location denied"
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let fix = locations.last else { return }
        position.text = String(format: "%.6f %.6f", fix.coordinate.latitude, fix.coordinate.longitude)
        motion.text = String(format: "%.1f %.1f %.1f %.1f %.1f %.1f %.1f", fix.altitude, fix.course, fix.speed,
                             fix.horizontalAccuracy, fix.verticalAccuracy, fix.courseAccuracy, fix.speedAccuracy)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        position.text = "No fix"
    }
}
