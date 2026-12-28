import CoreLocation
import Foundation

/// The sections that readings are listed under.
enum ReadingGroup: CaseIterable, Identifiable {
    case speed, position, compass, fused, raw, barometer, steps, device

    var id: Self { self }

    var title: String {
        switch self {
        case .speed: "GPS speed"
        case .position: "GPS position"
        case .compass: "Compass"
        case .fused: "Motion, combined by iOS"
        case .raw: "Motion, raw sensors"
        case .barometer: "Barometer"
        case .steps: "Steps and activity"
        case .device: "Device"
        }
    }

    var readings: [Reading] { Reading.allCases.filter { $0.group == self } }
}

/// Everything the app can show. The raw values are saved in the custom page, so don't rename them.
enum Reading: String, CaseIterable, Identifiable {
    case speed
    case latitude, longitude, positionAccuracy, altitude, altitudeAccuracy, course, floor, fixAge
    case trueHeading, magneticHeading, headingAccuracy
    case attitude, quaternion, fusedRotationRate, gravity, userAcceleration
    case calibratedMagneticField, magneticCalibration, fusedHeading
    case accelerometer, gyroscope, magnetometer
    case pressure, cabinAltitude, relativeAltitude, absoluteAltitude, absoluteAltitudeAccuracy
    case activity, activityConfidence, steps, distance, floorsUp, floorsDown, pace, cadence
    case battery, power, thermalState, orientation, brightness, proximity, timesCovered, soundLevel

    var id: Self { self }

    var group: ReadingGroup {
        switch self {
        case .speed: .speed
        case .latitude, .longitude, .positionAccuracy, .altitude, .altitudeAccuracy, .course, .floor, .fixAge:
            .position
        case .trueHeading, .magneticHeading, .headingAccuracy: .compass
        case .attitude, .quaternion, .fusedRotationRate, .gravity, .userAcceleration,
             .calibratedMagneticField, .magneticCalibration, .fusedHeading: .fused
        case .accelerometer, .gyroscope, .magnetometer: .raw
        case .pressure, .cabinAltitude, .relativeAltitude, .absoluteAltitude, .absoluteAltitudeAccuracy: .barometer
        case .activity, .activityConfidence, .steps, .distance, .floorsUp, .floorsDown, .pace, .cadence: .steps
        case .battery, .power, .thermalState, .orientation, .brightness, .proximity, .timesCovered, .soundLevel:
            .device
        }
    }

    /// Makes sense on its own, because the custom page shows readings without their section.
    var title: String {
        switch self {
        case .speed: "GPS speed"
        case .latitude: "Latitude"
        case .longitude: "Longitude"
        case .positionAccuracy: "Position accuracy"
        case .altitude: "GPS altitude"
        case .altitudeAccuracy: "GPS altitude accuracy"
        case .course: "Direction of travel"
        case .floor: "Building floor"
        case .fixAge: "Last GPS fix"
        case .trueHeading: "True north heading"
        case .magneticHeading: "Magnetic heading"
        case .headingAccuracy: "Compass accuracy"
        case .attitude: "Attitude"
        case .quaternion: "Attitude quaternion"
        case .fusedRotationRate: "Rotation rate"
        case .gravity: "Gravity"
        case .userAcceleration: "Acceleration without gravity"
        case .calibratedMagneticField: "Calibrated magnetic field"
        case .magneticCalibration: "Magnetic calibration"
        case .fusedHeading: "Motion heading"
        case .accelerometer: "Accelerometer"
        case .gyroscope: "Gyroscope"
        case .magnetometer: "Magnetometer"
        case .pressure: "Air pressure"
        case .cabinAltitude: "Cabin altitude"
        case .relativeAltitude: "Height change since opening"
        case .absoluteAltitude: "Altitude above sea level"
        case .absoluteAltitudeAccuracy: "Sea level altitude accuracy"
        case .activity: "Activity"
        case .activityConfidence: "Activity confidence"
        case .steps: "Steps since opening"
        case .distance: "Distance walked"
        case .floorsUp: "Floors up"
        case .floorsDown: "Floors down"
        case .pace: "Pace"
        case .cadence: "Cadence"
        case .battery: "Battery"
        case .power: "Power"
        case .thermalState: "Temperature state"
        case .orientation: "Orientation"
        case .brightness: "Screen brightness"
        case .proximity: "Proximity sensor"
        case .timesCovered: "Times covered"
        case .soundLevel: "Sound level"
        }
    }
}

struct ReadingValue {
    struct Part {
        var label: String
        var text: String
        /// The unrounded value, for recordings. Nil for text and missing readings.
        var number: Double?
    }

    /// One part without a label, or one part per axis.
    var parts: [Part]
    /// A single value also has its unit in the text.
    var unit = ""

    init(_ text: String) {
        parts = [Part(label: "", text: text)]
    }

    init(_ value: Double?, decimals: Int = 2, unit: String = "") {
        parts = [Part(label: "", text: format(value, decimals: decimals, unit: unit), number: value)]
        self.unit = unit
    }

    init(accuracy: Double?, unit: String) {
        parts = [Part(label: "", text: formatAccuracy(accuracy, unit: unit), number: accuracy)]
        self.unit = unit
    }

    init(count: Int?) { self.init(count.map(Double.init), decimals: 0) }

    init(_ values: [(String, Double?)], decimals: Int, unit: String) {
        parts = values.map { Part(label: $0.0, text: format($0.1, decimals: decimals), number: $0.1) }
        self.unit = unit
    }

    init(_ vector: Vector?, decimals: Int = 3, unit: String, labels: [String] = ["X", "Y", "Z"]) {
        self.init(Array(zip(labels, [vector?.x, vector?.y, vector?.z])), decimals: decimals, unit: unit)
    }
}

extension Reading {
    @MainActor
    func value(from sensors: Sensors) -> ReadingValue {
        // Looked up only when used. A row redraws whenever anything it has read changes.
        var fix: CLLocation? { sensors.location.location }
        var heading: CLHeading? { sensors.location.heading }
        var fused: FusedMotion? { sensors.motion.fused }
        var raw: RawMotion { sensors.motion.raw }
        var barometer: Barometer { sensors.motion.barometer }
        var steps: Steps? { sensors.motion.steps }
        let device = sensors.device

        switch self {
        case .speed:
            let unit = sensors.speedUnit
            return ReadingValue(sensors.speed.map(unit.convert), decimals: 1, unit: unit.rawValue)

        case .latitude:
            return ReadingValue(fix?.validCoordinate?.latitude, decimals: 6, unit: "°")
        case .longitude:
            return ReadingValue(fix?.validCoordinate?.longitude, decimals: 6, unit: "°")
        case .positionAccuracy:
            return ReadingValue(accuracy: fix?.horizontalAccuracy.validReading, unit: "m")
        case .altitude:
            return ReadingValue(fix?.validAltitude, decimals: 1, unit: "m")
        case .altitudeAccuracy:
            return ReadingValue(accuracy: fix?.validAltitude == nil ? nil : fix?.verticalAccuracy, unit: "m")
        case .course:
            return ReadingValue(fix?.course.validReading, decimals: 0, unit: "°")
        case .floor:
            return ReadingValue(count: fix?.floor?.level)
        case .fixAge:
            let age = fix.map { max(0, sensors.second.timeIntervalSince($0.timestamp)) }
            return ReadingValue(age, decimals: 0, unit: "s ago")

        case .trueHeading:
            return ReadingValue(heading?.trueHeading.validReading, decimals: 0, unit: "°")
        case .magneticHeading:
            return ReadingValue(heading?.magneticHeading.validReading, decimals: 0, unit: "°")
        case .headingAccuracy:
            return ReadingValue(accuracy: heading?.headingAccuracy.validReading, unit: "°")

        case .attitude:
            return ReadingValue(fused?.rollPitchYaw, decimals: 1, unit: "°", labels: ["Roll", "Pitch", "Yaw"])
        case .quaternion:
            let q = fused?.quaternion
            return ReadingValue([("W", q?.w), ("X", q?.x), ("Y", q?.y), ("Z", q?.z)], decimals: 3, unit: "")
        case .fusedRotationRate:
            return ReadingValue(fused?.rotationRate, unit: "rad/s")
        case .gravity:
            return ReadingValue(fused?.gravity, unit: "g")
        case .userAcceleration:
            return ReadingValue(fused?.userAcceleration, unit: "g")
        case .calibratedMagneticField:
            return ReadingValue(fused?.magneticField, decimals: 1, unit: "µT")
        case .magneticCalibration:
            return ReadingValue(fused?.magneticFieldAccuracy ?? noReading)
        case .fusedHeading:
            return ReadingValue(fused?.heading, decimals: 0, unit: "°")

        case .accelerometer:
            return ReadingValue(raw.acceleration, unit: "g")
        case .gyroscope:
            return ReadingValue(raw.rotationRate, unit: "rad/s")
        case .magnetometer:
            return ReadingValue(raw.magneticField, decimals: 1, unit: "µT")

        case .pressure:
            return ReadingValue(barometer.pressure, decimals: 1, unit: "hPa")
        case .cabinAltitude:
            // Only from the pressure, so on the ground it changes with the weather.
            return ReadingValue(barometer.pressure.flatMap(StandardAir.altitude), decimals: 0, unit: "m")
        case .relativeAltitude:
            return ReadingValue(barometer.relativeAltitude, unit: "m")
        case .absoluteAltitude:
            return ReadingValue(barometer.absoluteAltitude, decimals: 1, unit: "m")
        case .absoluteAltitudeAccuracy:
            return ReadingValue(accuracy: barometer.absoluteAltitudeAccuracy, unit: "m")

        case .activity:
            return ReadingValue(sensors.motion.activity?.name ?? noReading)
        case .activityConfidence:
            return ReadingValue(sensors.motion.activity?.confidence ?? noReading)
        case .steps:
            return ReadingValue(count: steps?.count)
        case .distance:
            return ReadingValue(steps?.distance, decimals: 0, unit: "m")
        case .floorsUp:
            return ReadingValue(count: steps?.floorsUp)
        case .floorsDown:
            return ReadingValue(count: steps?.floorsDown)
        case .pace:
            return ReadingValue(steps?.pace, unit: "s/m")
        case .cadence:
            return ReadingValue(steps?.cadence, decimals: 1, unit: "steps/s")

        case .battery:
            return ReadingValue(device.batteryLevel, decimals: 0, unit: "%")
        case .power:
            return ReadingValue(device.batteryState)
        case .thermalState:
            return ReadingValue(device.thermalState)
        case .orientation:
            return ReadingValue(device.orientation)
        case .brightness:
            return ReadingValue(device.brightness, decimals: 0, unit: "%")
        case .proximity:
            return ReadingValue(device.isProximityOn ? (device.isNear ? "Near" : "Clear") : "Off")
        case .timesCovered:
            return ReadingValue(count: device.isProximityOn ? device.timesCovered : nil)
        case .soundLevel:
            return device.isMicrophoneOn
                ? ReadingValue(device.soundLevel, decimals: 0, unit: "dBFS") : ReadingValue("Off")
        }
    }
}

extension CLLocation {
    // Core Location marks an unusable position or altitude through its accuracy.
    var validCoordinate: CLLocationCoordinate2D? { horizontalAccuracy >= 0 ? coordinate : nil }
    var validAltitude: Double? { verticalAccuracy > 0 ? altitude : nil }
}
