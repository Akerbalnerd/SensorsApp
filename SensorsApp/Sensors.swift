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
    /// The latest acceleration without gravity, oldest first.
    private(set) var accelerationTrace: [Vector] = []
    static let traceLength = 100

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
            if let acceleration = motion.fused?.userAcceleration {
                accelerationTrace.append(acceleration)
                accelerationTrace.removeFirst(max(0, accelerationTrace.count - Self.traceLength))
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// The accuracy of the current speed, or why there is no speed.
    var speedCaption: String {
        if location.isDenied { return "Location access is off for this app in Settings." }
        if location.isApproximate { return "Turn on Precise Location for this app in Settings to get speed." }
        guard location.currentSpeed(at: now) != nil else { return "Waiting for GPS. It works best outdoors." }
        guard let accuracy = location.location?.speedAccuracy.validReading else { return "Accuracy unknown" }
        return "± \(format(speedUnit.convert(metersPerSecond: accuracy), decimals: 1, unit: speedUnit.rawValue))"
    }
}
