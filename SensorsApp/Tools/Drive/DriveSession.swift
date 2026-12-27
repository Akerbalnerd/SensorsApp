import Foundation
import Observation

enum SprintTarget: String, CaseIterable, Identifiable {
    case fiftyKilometers, hundredKilometers, sixtyMiles

    var id: Self { self }

    var title: String {
        switch self {
        case .fiftyKilometers: "0–50 km/h"
        case .hundredKilometers: "0–100 km/h"
        case .sixtyMiles: "0–60 mph"
        }
    }

    var metersPerSecond: Double {
        switch self {
        case .fiftyKilometers: 50 / 3.6
        case .hundredKilometers: 100 / 3.6
        case .sixtyMiles: 60 * 1609.344 / 3600
        }
    }
}

/// Keeps the drive's best values. It measures whenever GPS or motion is on, so also on the pages that show those.
@MainActor
@Observable
final class DriveSession {
    var target: SprintTarget {
        didSet {
            UserDefaults.standard.set(target.rawValue, forKey: "sprintTarget")
            timer.target = target.metersPerSecond
        }
    }
    private(set) var timer: SprintTimer
    /// In m/s.
    private(set) var topSpeed: Double?
    private(set) var force: CarForce?
    private(set) var strongest = (speedingUp: 0.0, braking: 0.0, turning: 0.0)
    @ObservationIgnored private var lastFix: Date?

    init() {
        let target = UserDefaults.standard.string(forKey: "sprintTarget").flatMap(SprintTarget.init) ?? .hundredKilometers
        self.target = target
        timer = SprintTimer(target: target.metersPerSecond)
    }

    func reset() {
        timer.reset()
        topSpeed = nil
        strongest = (0, 0, 0)
    }

    func refresh(from sensors: Sensors) {
        if let fix = sensors.location.location, fix.timestamp != lastFix,
           let speed = sensors.speed {
            lastFix = fix.timestamp
            timer.add(speed: speed, at: fix.timestamp)
            if speed > topSpeed ?? -1 { topSpeed = speed }
        }
        guard let motion = sensors.motion.fused else {
            if force != nil { force = nil }
            return
        }
        let measured = CarForce(acceleration: motion.userAcceleration, gravity: motion.gravity)
        let eased = force?.eased(to: measured, by: 0.3) ?? measured
        force = eased
        let new = (speedingUp: max(strongest.speedingUp, eased.forward), braking: max(strongest.braking, -eased.forward),
                   turning: max(strongest.turning, abs(eased.right)))
        if new != strongest { strongest = new }
    }
}
