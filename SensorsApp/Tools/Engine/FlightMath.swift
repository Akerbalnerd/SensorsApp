import Foundation

enum AltitudeUnit: String, CaseIterable, Identifiable {
    case feet = "ft"
    case meters = "m"

    var id: Self { self }

    func convert(meters: Double) -> Double { self == .feet ? meters / 0.3048 : meters }

    /// Airliners show climb in feet per minute.
    var climbUnit: String { self == .feet ? "ft/min" : "m/s" }

    func convert(climb metersPerSecond: Double) -> Double {
        self == .feet ? metersPerSecond / 0.3048 * 60 : metersPerSecond
    }
}

/// The international standard atmosphere, up to 20 km. The real air differs from it with the weather.
enum StandardAir {
    /// In hPa.
    static let seaLevelPressure = 1013.25

    /// The height in meters where the standard atmosphere has this pressure in hPa.
    static func altitude(pressure: Double) -> Double? {
        guard pressure > 0 else { return nil }
        return 44_330.77 * (1 - pow(pressure / seaLevelPressure, 0.190263))
    }

    /// In °C.
    static func temperature(altitude: Double) -> Double { 15 - 0.0065 * min(altitude, 11_000) }

    /// In hPa.
    static func pressure(altitude: Double) -> Double {
        let lower = seaLevelPressure * pow(1 - min(altitude, 11_000) / 44_330.77, 1 / 0.190263)
        // Above 11 km the temperature stays the same, which changes the formula.
        return altitude <= 11_000 ? lower : lower * exp(-(altitude - 11_000) / 6341.6)
    }

    /// In m/s.
    static func speedOfSound(altitude: Double) -> Double {
        20.0468 * (temperature(altitude: altitude) + 273.15).squareRoot()
    }
}

enum Globe {
    static let radius = 6_371_009.0

    /// Meters between two places along the shortest route.
    static func distance(from a: (latitude: Double, longitude: Double), to b: (latitude: Double, longitude: Double)) -> Double {
        let (φ1, φ2) = (a.latitude * .pi / 180, b.latitude * .pi / 180)
        let (dφ, dλ) = (φ2 - φ1, (b.longitude - a.longitude) * .pi / 180)
        let h = pow(sin(dφ / 2), 2) + cos(φ1) * cos(φ2) * pow(sin(dλ / 2), 2)
        return 2 * radius * asin(min(1, h.squareRoot()))
    }

    /// The direction to start in, in degrees from north.
    static func bearing(from a: (latitude: Double, longitude: Double), to b: (latitude: Double, longitude: Double)) -> Double {
        let (φ1, φ2) = (a.latitude * .pi / 180, b.latitude * .pi / 180)
        let dλ = (b.longitude - a.longitude) * .pi / 180
        let angle = atan2(sin(dλ) * cos(φ2), cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)) * 180 / .pi
        return angle < 0 ? angle + 360 : angle
    }

    /// Meters to the horizon over flat land or sea. Bending of light, which adds a little, is left out.
    static func horizon(altitude: Double) -> Double {
        let height = max(0, altitude)
        return (height * (2 * radius + height)).squareRoot()
    }
}

/// How fast a value changes, from a straight line through its latest samples.
struct RollingSlope: Sendable {
    /// In seconds.
    let window: Double
    let minimumSpan: Double
    /// A longer pause, such as while the app was closed, starts over.
    let longestGap: Double
    private var samples: [(time: Date, value: Double)] = []

    init(window: Double, minimumSpan: Double, longestGap: Double = 10) {
        (self.window, self.minimumSpan, self.longestGap) = (window, minimumSpan, longestGap)
    }

    var latest: Double? { samples.last?.value }

    mutating func reset() { samples = [] }

    mutating func add(_ value: Double, at time: Date) {
        if let last = samples.last {
            guard time > last.time else { return }
            if time.timeIntervalSince(last.time) > longestGap { samples = [] }
        }
        samples.append((time, value))
        samples.removeAll { time.timeIntervalSince($0.time) > window }
    }

    /// Per second.
    var slope: Double? {
        guard let first = samples.first, let last = samples.last,
              last.time.timeIntervalSince(first.time) >= minimumSpan else { return nil }
        let count = Double(samples.count)
        let times = samples.map { $0.time.timeIntervalSince(first.time) }
        let (meanTime, meanValue) = (times.reduce(0, +) / count, samples.reduce(0) { $0 + $1.value } / count)
        var (up, down) = (0.0, 0.0)
        for (time, sample) in zip(times, samples) {
            up += (time - meanTime) * (sample.value - meanValue)
            down += (time - meanTime) * (time - meanTime)
        }
        return down > 0 ? up / down : nil
    }
}

/// How far the plane leans, from how quickly its direction changes. A phone can't feel it, because in a clean turn
/// the push of the turn and gravity add up to straight down through the floor.
struct BankEstimator: Sendable {
    private var course = RollingSlope(window: 10, minimumSpan: 4)

    /// `course` in degrees from north.
    mutating func add(course new: Double, at time: Date) {
        // Without the jump from 359° to 0°.
        let previous = course.latest ?? new
        course.add(previous + (new - previous).remainder(dividingBy: 360), at: time)
    }

    mutating func reset() { course.reset() }

    /// In degrees, positive to the right. `speed` in m/s.
    func bank(speed: Double) -> Double? {
        course.slope.map { atan(speed * $0 * .pi / 180 / 9.80665) * 180 / .pi }
    }
}

/// How bumpy the ride is, from up and down acceleration of a phone that lies still.
struct BumpMeter: Sendable {
    enum Roughness: String, Sendable {
        case smooth = "Smooth", light = "Light bumps", bumpy = "Bumpy", rough = "Rough"
    }

    /// In seconds.
    static let window = 10.0
    static let plotLength = 100
    /// In rad/s. A plane turns slower than this, so someone is moving the phone.
    private static let handling = 0.5

    /// Up and down acceleration in g, oldest first, for the plot.
    private(set) var trace: [Double] = []
    /// The strongest bump in g, without the times when the phone was moved.
    private(set) var strongest: Double?
    private var samples: [(time: Date, value: Double, isCounted: Bool)] = []
    private var lastHandled: Date?
    private(set) var isHandled = false

    /// The strongest bump of the last ten seconds in g.
    var level: Double? { isHandled ? nil : samples.map { abs($0.value) }.max() }

    var roughness: Roughness? {
        level.map {
            switch $0 {
            case ..<0.05: .smooth
            case ..<0.2: .light
            case ..<0.5: .bumpy
            default: .rough
            }
        }
    }

    mutating func reset() { self = BumpMeter() }

    /// `vertical` in g, `rotation` in rad/s.
    mutating func add(vertical: Double, rotation: Double, at time: Date) {
        if let last = samples.last?.time, time < last || time.timeIntervalSince(last) > 5 { samples = [] }
        trace.append(vertical)
        trace.removeFirst(max(0, trace.count - Self.plotLength))
        if rotation > Self.handling {
            lastHandled = time
            // The moments before the phone turned belong to picking it up.
            samples = []
        }
        isHandled = lastHandled.map { (0..<2).contains(time.timeIntervalSince($0)) } ?? false
        guard !isHandled else { return }
        samples.append((time, vertical, false))
        samples.removeAll { time.timeIntervalSince($0.time) > Self.window }
        // Counted a second later, when it's clear that nobody was picking the phone up.
        for index in samples.indices where !samples[index].isCounted && time.timeIntervalSince(samples[index].time) >= 1 {
            samples[index].isCounted = true
            strongest = max(strongest ?? 0, abs(samples[index].value))
        }
    }

    /// The part of the acceleration that points up, in g, however the phone lies.
    static func vertical(acceleration a: Vector, gravity g: Vector) -> Double {
        let size = max(0.001, (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot())
        return -(a.x * g.x + a.y * g.y + a.z * g.z) / size
    }
}
