import CoreLocation
import Observation

@MainActor
@Observable
final class LocationSensor: NSObject {
    private(set) var location: CLLocation?
    private(set) var heading: CLHeading?
    private(set) var isDenied = false
    private(set) var isApproximate = false

    /// Keeps the app running and measuring while it isn't in front, for as long as the position is wanted.
    @ObservationIgnored var runsInBackground = false {
        didSet {
            guard runsInBackground != oldValue else { return }
            // Applies to updates that start from now on.
            manager.stopUpdatingLocation()
            updatePower()
        }
    }

    private let manager = CLLocationManager()
    @ObservationIgnored private var isAllowed = false
    @ObservationIgnored private var wantsPosition = false
    @ObservationIgnored private var wantsHeading = false
    /// Without it iOS may still pause the app after a minute or so.
    @ObservationIgnored private var backgroundSession: CLBackgroundActivitySession?

    private func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.headingFilter = 1 // Shown in whole degrees.
        manager.requestWhenInUseAuthorization()
    }

    /// Switches GPS and the compass on or off. Asks for permission the first time.
    func setActive(position: Bool, heading: Bool) {
        (wantsPosition, wantsHeading) = (position, heading)
        if manager.delegate == nil {
            // The answer comes back through the delegate, which then switches them on.
            if position || heading { start() }
        } else {
            updatePower()
        }
    }

    private func updatePower() {
        guard isAllowed else { return }
        let runsInBackground = runsInBackground && wantsPosition
        manager.allowsBackgroundLocationUpdates = runsInBackground
        if !runsInBackground {
            backgroundSession?.invalidate()
            backgroundSession = nil
        } else if backgroundSession == nil {
            backgroundSession = CLBackgroundActivitySession()
        }
        if wantsPosition { manager.startUpdatingLocation() } else { manager.stopUpdatingLocation() }
        guard CLLocationManager.headingAvailable() else { return }
        if wantsHeading { manager.startUpdatingHeading() } else { manager.stopUpdatingHeading() }
    }

    /// Speed in m/s, or nil when there is no usable reading. An old fix does not count as the current speed.
    func currentSpeed(at now: Date) -> Double? {
        guard let location, now.timeIntervalSince(location.timestamp) < 10 else { return nil }
        return location.speed.validReading
    }
}

extension LocationSensor: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        isDenied = status == .denied || status == .restricted
        isApproximate = manager.accuracyAuthorization == .reducedAccuracy

        isAllowed = status == .authorizedWhenInUse || status == .authorizedAlways
        if isAllowed {
            updatePower()
        } else {
            location = nil
            heading = nil
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        location = locations.last
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        heading = newHeading
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Core Location keeps trying after a failed fix, and the screen shows the last fix's age.
    }
}
