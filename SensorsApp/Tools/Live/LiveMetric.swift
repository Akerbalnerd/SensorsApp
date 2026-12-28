import Foundation

/// Something the Live Activity can show: a reading that makes sense as a single value, or a value of the Flight tool.
enum LiveMetric: Hashable, Identifiable, Sendable {
    case reading(Reading)
    case flight(FlightMetric)

    enum FlightMetric: String, CaseIterable, Sendable {
        case timeLeft, distanceLeft, arrival, timeInAir, climb, cabinClimb, bumps, outsideAir
    }

    /// Saved in the settings.
    var id: String {
        switch self {
        case .reading(let reading): reading.rawValue
        case .flight(let metric): "flight." + metric.rawValue
        }
    }

    init?(id: String) {
        guard let metric = Self.sections.lazy.flatMap(\.metrics).first(where: { $0.id == id }) else { return nil }
        self = metric
    }

    /// Everything to choose from.
    static let sections: [(title: String, metrics: [LiveMetric])] =
        [("Flight", FlightMetric.allCases.map(LiveMetric.flight))]
        + ReadingGroup.allCases.map { group in
            (group.title, group.readings.filter { !unsuitable.contains($0) }.map(LiveMetric.reading))
        }

    /// Three or four numbers that belong together, or sensors that are off while the app is in the background.
    private static let unsuitable: Set<Reading> = [
        .attitude, .quaternion, .gravity, .brightness, .proximity, .timesCovered, .soundLevel,
    ]

    var title: String {
        switch self {
        case .reading(let reading): reading.title
        case .flight(.timeLeft): "Flight time left"
        case .flight(.distanceLeft): "Flight distance left"
        case .flight(.arrival): "Arrival, local time"
        case .flight(.timeInAir): "Time in the air"
        case .flight(.climb): "Climb"
        case .flight(.cabinClimb): "Cabin climb"
        case .flight(.bumps): "Bumps"
        case .flight(.outsideAir): "Outside air, estimated"
        }
    }

    /// Three of these fit next to each other.
    var shortTitle: String {
        switch self {
        case .reading(let reading):
            switch reading {
            case .positionAccuracy: "Accuracy"
            case .altitudeAccuracy: "Alt. accuracy"
            case .course: "Direction"
            case .floor: "Floor"
            case .trueHeading: "True north"
            case .magneticHeading: "Magnetic north"
            case .headingAccuracy: "Compass acc."
            case .fusedRotationRate: "Rotation"
            case .userAcceleration: "Acceleration"
            case .calibratedMagneticField: "Magnetic field"
            case .magneticCalibration: "Calibration"
            case .relativeAltitude: "Height change"
            case .absoluteAltitude: "Altitude"
            case .absoluteAltitudeAccuracy: "Alt. accuracy"
            case .activityConfidence: "Confidence"
            case .steps: "Steps"
            case .distance: "Walked"
            case .thermalState: "Temperature"
            default: reading.title
            }
        case .flight(.timeLeft): "Time left"
        case .flight(.distanceLeft): "Distance left"
        case .flight(.arrival): "Arrival"
        case .flight(.timeInAir): "In the air"
        case .flight(.outsideAir): "Outside air"
        case .flight(.climb), .flight(.cabinClimb), .flight(.bumps): title
        }
    }

    var symbol: String {
        switch self {
        case .reading(let reading):
            switch reading {
            case .altitude, .absoluteAltitude, .relativeAltitude: "mountain.2"
            case .course: "location.north"
            case .cabinAltitude: "airplane"
            case .battery, .power: "battery.100"
            case .thermalState: "thermometer"
            default:
                switch reading.group {
                case .speed: "speedometer"
                case .position: "location"
                case .compass: "location.north.line"
                case .fused, .raw: "gyroscope"
                case .barometer: "barometer"
                case .steps: "figure.walk"
                case .device: "iphone"
                }
            }
        case .flight(.timeLeft), .flight(.timeInAir): "clock"
        case .flight(.distanceLeft): "airplane"
        case .flight(.arrival): "airplane.arrival"
        case .flight(.climb), .flight(.cabinClimb): "arrow.up.right"
        case .flight(.bumps): "waveform.path"
        case .flight(.outsideAir): "thermometer"
        }
    }

    var needs: SensorNeeds {
        switch self {
        case .reading(let reading): reading.group.needs
        case .flight(.cabinClimb): []
        case .flight(.bumps): .fusedMotion
        case .flight: .location
        }
    }

    /// Only the Flight tool knows where the flight goes.
    var needsDestination: Bool {
        [.flight(.timeLeft), .flight(.distanceLeft), .flight(.arrival)].contains(self)
    }
}

extension LiveMetric {
    @MainActor
    func item(from sensors: Sensors, flight: FlightSession) -> LiveItem {
        var item = LiveItem(title: shortTitle, symbol: symbol, value: noReading)
        switch self {
        case .flight(.timeLeft):
            // To the second, because every change is sent.
            item.clock = flight.arrival.map { .until(Self.wholeSecond($0)) }
        case .flight(.timeInAir) where flight.trip.phase == .flying:
            item.clock = flight.trip.start.map { .since(Self.wholeSecond($0)) }
        default:
            (item.value, item.unit) = Self.split(text(from: sensors, flight: flight))
        }
        return item
    }

    @MainActor
    private func text(from sensors: Sensors, flight: FlightSession) -> String {
        let altitude = flight.current?.altitude
        switch self {
        // In the unit chosen for flights.
        case .reading(.altitude): return flight.altitudeUnit.text(sensors.location.location?.validAltitude)
        case .reading(.cabinAltitude):
            return flight.altitudeUnit.text(sensors.motion.barometer.pressure.flatMap(StandardAir.altitude))
        case .reading(let reading): return Self.singleText(reading.value(from: sensors))
        case .flight(.timeLeft): return noReading
        case .flight(.distanceLeft): return sensors.speedUnit.distanceText(flight.distanceLeft)
        case .flight(.arrival): return flight.destination?.localTime(flight.arrival) ?? noReading
        case .flight(.timeInAir): return formatDuration(flight.trip.duration(at: sensors.second))
        case .flight(.climb): return flight.altitudeUnit.text(climb: flight.climb)
        case .flight(.cabinClimb): return flight.altitudeUnit.text(climb: flight.cabinClimb)
        case .flight(.bumps): return flight.bumps.isHandled ? "Moving" : flight.bumps.roughness?.rawValue ?? noReading
        case .flight(.outsideAir): return format(altitude.map(StandardAir.temperature), decimals: 0, unit: "°C")
        }
    }

    /// The text, or the overall strength of a reading with a part for each axis.
    static func singleText(_ value: ReadingValue) -> String {
        guard value.parts.count > 1 else { return value.parts.first?.text ?? noReading }
        let numbers = value.parts.compactMap(\.number)
        guard numbers.count == value.parts.count else { return noReading }
        let strength = numbers.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return format(strength, decimals: value.unit == "µT" ? 0 : 2, unit: value.unit)
    }

    /// Takes the unit off a number, such as "km/h" off "890 km/h". Other text stays whole.
    static func split(_ text: String) -> (value: String, unit: String) {
        let isAccuracy = text.hasPrefix("± ")
        let words = text.dropFirst(isAccuracy ? 2 : 0).split(separator: " ", maxSplits: 1)
        guard words.count == 2, Double(words[0]) != nil else { return (text, "") }
        return ((isAccuracy ? "± " : "") + words[0], String(words[1]))
    }

    private static func wholeSecond(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded())
    }
}
