import CoreMotion
import Observation

struct Vector {
    var x, y, z: Double
}

/// Straight from the hardware, bias and noise included.
struct RawMotion {
    var acceleration: Vector?
    var rotationRate: Vector?
    var magneticField: Vector?
}

/// What iOS computes by fusing the accelerometer, gyroscope and magnetometer.
struct FusedMotion {
    var rollPitchYaw: Vector
    var quaternion: (w: Double, x: Double, y: Double, z: Double)
    var rotationRate: Vector
    var gravity: Vector
    var userAcceleration: Vector
    var magneticField: Vector?
    var magneticFieldAccuracy: String
    var heading: Double?
}

struct Barometer {
    var pressure: Double?
    var relativeAltitude: Double?
    var absoluteAltitude: Double?
    var absoluteAltitudeAccuracy: Double?
}

struct Steps: Sendable {
    var count: Int
    var distance: Double?
    var floorsUp: Int?
    var floorsDown: Int?
    var pace: Double?
    var cadence: Double?
}

struct Activity {
    var name: String
    var confidence: String
}

@MainActor
@Observable
final class MotionSensors {
    private(set) var raw = RawMotion()
    private(set) var fused: FusedMotion?
    private(set) var barometer = Barometer()
    private(set) var steps: Steps?
    private(set) var activity: Activity?
    private(set) var isDenied = false

    /// How far the phone leans to its right in degrees, or nil when it lies too flat to tell.
    var sideTilt: Double? {
        guard let gravity = fused?.gravity, hypot(gravity.x, gravity.y) > 0.2 else { return nil }
        return atan2(gravity.x, -gravity.y) * 180 / .pi
    }

    private let motion = CMMotionManager()
    private let altimeter = CMAltimeter()
    private let pedometer = CMPedometer()
    private let activityManager = CMMotionActivityManager()

    func start() {
        #if targetEnvironment(simulator)
        showSimulatedReadings()
        #else
        startAltimeter()
        startPedometer()
        startActivity()
        #endif
    }

    /// Copies the newest motion samples for display. Called on every screen refresh.
    func refresh(_ active: SensorNeeds) {
        #if !targetEnvironment(simulator)
        if active.contains(.rawMotion) {
            raw = RawMotion(
                acceleration: motion.accelerometerData.map {
                    Vector(x: $0.acceleration.x, y: $0.acceleration.y, z: $0.acceleration.z)
                },
                rotationRate: motion.gyroData.map {
                    Vector(x: $0.rotationRate.x, y: $0.rotationRate.y, z: $0.rotationRate.z)
                },
                magneticField: motion.magnetometerData.map {
                    Vector(x: $0.magneticField.x, y: $0.magneticField.y, z: $0.magneticField.z)
                })
        }
        if active.contains(.fusedMotion) { fused = motion.deviceMotion.map(FusedMotion.init) }

        let status = CMMotionActivityManager.authorizationStatus()
        let isDenied = status == .denied || status == .restricted
        if isDenied != self.isDenied { self.isDenied = isDenied }
        #else
        guard active.contains(.fusedMotion), var fused else { return }
        defer { self.fused = fused }
        // Some movement, so the acceleration plot has something to draw.
        let time = Date.now.timeIntervalSinceReferenceDate
        fused.userAcceleration = Vector(
            x: 0.04 * sin(time * 2.1), y: 0.03 * sin(time * 3.7 + 1), z: 0.02 * sin(time * 6.3 + 2)
        )
        // As if a piece of iron passes by now and then.
        fused.magneticField?.z = -36.1 - 45 * pow(max(0, sin(time * 0.8)), 4)
        #endif
    }

    /// Switches the motion sensors on or off.
    func setActive(fused wantsFused: Bool, raw wantsRaw: Bool) {
        #if !targetEnvironment(simulator)
        // Twice as often as the screen refreshes.
        let interval = 1.0 / 20
        if !wantsRaw {
            motion.stopAccelerometerUpdates()
            motion.stopGyroUpdates()
            motion.stopMagnetometerUpdates()
            raw = RawMotion()
        } else {
            motion.accelerometerUpdateInterval = interval
            motion.gyroUpdateInterval = interval
            motion.magnetometerUpdateInterval = interval
            if motion.isAccelerometerAvailable, !motion.isAccelerometerActive { motion.startAccelerometerUpdates() }
            if motion.isGyroAvailable, !motion.isGyroActive { motion.startGyroUpdates() }
            if motion.isMagnetometerAvailable, !motion.isMagnetometerActive { motion.startMagnetometerUpdates() }
        }
        if !wantsFused {
            motion.stopDeviceMotionUpdates()
            fused = nil
        } else if motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive {
            motion.deviceMotionUpdateInterval = interval
            // A north-referenced frame is what makes heading and the calibrated magnetic field available.
            let north = CMAttitudeReferenceFrame.xMagneticNorthZVertical
            let hasNorth = CMMotionManager.availableAttitudeReferenceFrames().contains(north)
            motion.startDeviceMotionUpdates(using: hasNorth ? north : .xArbitraryZVertical)
        }
        #endif
    }

    private func startAltimeter() {
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self, let data else { return }
                barometer.pressure = data.pressure.doubleValue * 10 // kPa to hPa
                barometer.relativeAltitude = data.relativeAltitude.doubleValue
            }
        }
        if CMAltimeter.isAbsoluteAltitudeAvailable() {
            altimeter.startAbsoluteAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self, let data else { return }
                barometer.absoluteAltitude = data.altitude
                barometer.absoluteAltitudeAccuracy = data.accuracy
            }
        }
    }

    private func startPedometer() {
        guard CMPedometer.isStepCountingAvailable() else { return }
        // Core Motion calls this on a background queue, so only plain values cross to the main actor.
        pedometer.startUpdates(from: .now) { @Sendable [weak self] data, _ in
            guard let data else { return }
            let steps = Steps(
                count: data.numberOfSteps.intValue,
                distance: data.distance?.doubleValue,
                floorsUp: data.floorsAscended?.intValue,
                floorsDown: data.floorsDescended?.intValue,
                pace: data.currentPace?.doubleValue,
                cadence: data.currentCadence?.doubleValue
            )
            Task { @MainActor in self?.steps = steps }
        }
    }

    private func startActivity() {
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        activityManager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let self, let activity else { return }
            self.activity = Activity(activity)
        }
    }

    #if targetEnvironment(simulator)
    /// The simulator has no motion hardware, so fixed values stand in to show the layout.
    private func showSimulatedReadings() {
        raw = RawMotion(
            acceleration: Vector(x: 0.021, y: -0.713, z: -0.698),
            rotationRate: Vector(x: 0.012, y: -0.034, z: 0.008),
            magneticField: Vector(x: -118.4, y: 62.7, z: -341.9)
        )
        fused = FusedMotion(
            rollPitchYaw: Vector(x: 1.7, y: 45.6, z: -112.3),
            quaternion: (w: 0.515, x: 0.207, y: -0.326, z: -0.765),
            rotationRate: Vector(x: 0.001, y: -0.002, z: 0.000),
            gravity: Vector(x: 0.021, y: -0.714, z: -0.700),
            userAcceleration: Vector(x: 0.000, y: 0.001, z: 0.002),
            magneticField: Vector(x: 12.6, y: -21.8, z: -36.1),
            magneticFieldAccuracy: "High",
            heading: 247.7
        )
        barometer = Barometer(
            pressure: 1013.2, relativeAltitude: 0.4, absoluteAltitude: 38.6, absoluteAltitudeAccuracy: 2.1
        )
        steps = Steps(count: 128, distance: 96.4, floorsUp: 1, floorsDown: 0, pace: 0.72, cadence: 1.8)
        activity = Activity(name: "Walking", confidence: "High")
    }
    #endif
}

private extension FusedMotion {
    init(_ data: CMDeviceMotion) {
        let degrees = 180 / Double.pi
        let attitude = data.attitude
        let field = data.magneticField
        rollPitchYaw = Vector(
            x: attitude.roll * degrees, y: attitude.pitch * degrees, z: attitude.yaw * degrees
        )
        let q = attitude.quaternion
        quaternion = (w: q.w, x: q.x, y: q.y, z: q.z)
        rotationRate = Vector(x: data.rotationRate.x, y: data.rotationRate.y, z: data.rotationRate.z)
        gravity = Vector(x: data.gravity.x, y: data.gravity.y, z: data.gravity.z)
        userAcceleration = Vector(
            x: data.userAcceleration.x, y: data.userAcceleration.y, z: data.userAcceleration.z
        )
        magneticField = field.accuracy == .uncalibrated
            ? nil : Vector(x: field.field.x, y: field.field.y, z: field.field.z)
        magneticFieldAccuracy = switch field.accuracy {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        default: "Not calibrated"
        }
        heading = data.heading.validReading
    }
}

private extension Activity {
    init(_ activity: CMMotionActivity) {
        name = if activity.automotive {
            activity.stationary ? "In a vehicle, stopped" : "In a vehicle"
        } else if activity.cycling {
            "Cycling"
        } else if activity.running {
            "Running"
        } else if activity.walking {
            "Walking"
        } else if activity.stationary {
            "Still"
        } else {
            "Unknown"
        }
        confidence = switch activity.confidence {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        @unknown default: "Unknown"
        }
    }
}
