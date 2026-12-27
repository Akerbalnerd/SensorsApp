import Foundation

/// Shown wherever a sensor has no valid reading.
let noReading = "—"

enum SpeedUnit: String, CaseIterable, Identifiable {
    case kilometersPerHour = "km/h"
    case milesPerHour = "mph"
    case metersPerSecond = "m/s"
    case knots = "kn"

    var id: Self { self }

    func convert(metersPerSecond speed: Double) -> Double {
        switch self {
        case .kilometersPerHour: speed * 3.6
        case .milesPerHour: speed * 3600 / 1609.344
        case .metersPerSecond: speed
        case .knots: speed * 3600 / 1852
        }
    }
}

extension Double {
    /// Core Location reports an unusable speed, course, heading or accuracy as a negative number.
    var validReading: Double? { self >= 0 ? self : nil }
}

func format(_ value: Double?, decimals: Int = 2, unit: String = "") -> String {
    guard let value, value.isFinite else { return noReading }
    var number = String(format: "%.\(decimals)f", value)
    // Noise around zero would otherwise flicker between "0.00" and "-0.00".
    if number.hasPrefix("-"), Double(number) == 0 { number.removeFirst() }
    if unit.isEmpty { return number }
    return unit == "°" ? number + unit : "\(number) \(unit)"
}

func formatAccuracy(_ value: Double?, unit: String) -> String {
    value == nil ? noReading : "± " + format(value, decimals: 0, unit: unit)
}

/// The nearest of the eight compass points, such as "NW" for 317°.
func compassPoint(_ degrees: Double) -> String {
    let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
    return points[Int((degrees / 45).rounded()) % points.count]
}
