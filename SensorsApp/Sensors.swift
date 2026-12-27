import Foundation
import Observation

/// Every sensor in one place, refreshed together for display.
@MainActor
@Observable
final class Sensors {
    let motion = MotionSensors()
    let location = LocationSensor()
    let device = DeviceSensors()
    private(set) var now = Date.now

    var speedUnit: SpeedUnit {
        didSet { UserDefaults.standard.set(speedUnit.rawValue, forKey: "speedUnit") }
    }

    init() {
        speedUnit = UserDefaults.standard.string(forKey: "speedUnit").flatMap(SpeedUnit.init) ?? .kilometersPerHour
    }

    /// Starts the sensors and keeps the readings fresh until the task is cancelled.
    func run() async {
        motion.start()
        location.start()
        device.start()
        while !Task.isCancelled {
            now = .now
            motion.refresh()
            device.refresh()
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
