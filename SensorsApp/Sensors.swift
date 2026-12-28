import Foundation
import Observation

/// Every sensor in one place, refreshed together for display.
///
/// Views only redraw when a value they read changes. So values that change less often than the refresh, such as `speed`,
/// have their own property, and views should prefer them to `now`.
@MainActor
@Observable
final class Sensors {
    let motion = MotionSensors()
    let location = LocationSensor()
    let device = DeviceSensors()
    /// The time of the latest refresh, about ten times a second.
    private(set) var now = Date.now
    /// The same, but it only changes once a second.
    private(set) var second = Date.now
    /// Current GPS speed in m/s, or nil when there is none.
    private(set) var speed: Double?
    /// The latest acceleration without gravity, oldest first.
    private(set) var accelerationTrace: [Vector] = []
    static let traceLength = 100
    /// Meters covered at GPS speed since the app opened.
    private(set) var distanceTravelled = 0.0

    var speedUnit: SpeedUnit {
        didSet { UserDefaults.standard.set(speedUnit.rawValue, forKey: "speedUnit") }
    }

    @ObservationIgnored private var requests: [UUID: SensorNeeds] = [:]
    @ObservationIgnored private var lastNeeded: [SensorNeeds: Date] = [:]
    @ObservationIgnored private var isRunning = false
    /// Set while the app runs in the background for a Live Activity.
    @ObservationIgnored var isInBackground = false
    /// What is switched on now.
    @ObservationIgnored private(set) var active: SensorNeeds = []

    init() {
        speedUnit = UserDefaults.standard.string(forKey: "speedUnit").flatMap(SpeedUnit.init) ?? .kilometersPerHour
    }

    /// Starts the sensors and keeps the readings fresh until the task is cancelled.
    func run(onRefresh: () -> Void) async {
        isRunning = true
        motion.start()
        device.start()
        updatePower()
        while !Task.isCancelled {
            refresh()
            onRefresh()
            // Nothing changes quickly when no sensor is needed, or only GPS and the compass with nobody watching.
            let isSlow = active.isEmpty || isInBackground && active.isSubset(of: [.location, .heading])
            try? await Task.sleep(for: .milliseconds(isSlow ? 500 : 100))
        }
        isRunning = false
    }

    /// Asks for sensors, replacing what the same `id` asked for before.
    func request(_ needs: SensorNeeds, for id: UUID) {
        guard requests[id] ?? [] != needs else { return }
        requests[id] = needs.isEmpty ? nil : needs
        updatePower()
    }

    private func refresh() {
        let previous = now
        now = .now
        if now.timeIntervalSince(second) >= 1 || now < second {
            second = now
            updatePower()
        }
        let speed = location.currentSpeed(at: now)
        if speed != self.speed { self.speed = speed }
        if let speed, speed > 0 {
            // A long gap means the app was in the background.
            distanceTravelled += speed * min(max(0, now.timeIntervalSince(previous)), 1)
        }
        motion.refresh(active)
        if active.contains(.device) { device.refresh() }
        if let acceleration = motion.fused?.userAcceleration {
            accelerationTrace.append(acceleration)
            accelerationTrace.removeFirst(max(0, accelerationTrace.count - Self.traceLength))
        }
    }

    private func updatePower() {
        guard isRunning else { return }
        let time = Date.now
        let needed = requests.values.reduce(into: SensorNeeds()) { $0.formUnion($1) }
        for need in SensorNeeds.single where needed.contains(need) { lastNeeded[need] = time }
        // Sensors stay on a little longer, so that switching pages doesn't restart them.
        let new = SensorNeeds.single.reduce(into: SensorNeeds()) { result, need in
            if let last = lastNeeded[need], (0..<4).contains(time.timeIntervalSince(last)) { result.formUnion(need) }
        }
        guard new != active else { return }
        active = new
        location.setActive(position: new.contains(.location), heading: new.contains(.heading))
        motion.setActive(fused: new.contains(.fusedMotion), raw: new.contains(.rawMotion))
        if new.contains(.device) { device.refresh() }
    }

    /// The accuracy of the current speed, or why there is no speed.
    var speedCaption: String {
        if location.isDenied { return "Location access is off for this app in Settings." }
        if location.isApproximate { return "Turn on Precise Location for this app in Settings to get speed." }
        guard speed != nil else { return "Waiting for GPS. It works best outdoors." }
        guard let accuracy = location.location?.speedAccuracy.validReading else { return "Accuracy unknown" }
        return "± \(format(speedUnit.convert(metersPerSecond: accuracy), decimals: 1, unit: speedUnit.rawValue))"
    }
}
