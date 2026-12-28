import Foundation

struct FlightFix: Sendable, Equatable {
    var time: Date
    var latitude: Double
    var longitude: Double
    /// Meters above sea level.
    var altitude: Double?
    /// Over the ground, in m/s.
    var speed: Double?
    /// In degrees from north.
    var course: Double?

    var place: (latitude: Double, longitude: Double) { (latitude, longitude) }
}

/// Notices takeoff and landing from GPS speed, and adds up the flight between them.
///
/// GPS often drops out in a cabin and the app pauses while the phone is locked, so it works with gaps between fixes.
struct FlightTrip: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable { case ground, flying, landed }

    private(set) var phase = Phase.ground
    /// Takeoff, or the first fix in the air if the app missed the takeoff.
    private(set) var start: Date?
    private(set) var sawTakeoff = false
    /// Nil if the app missed the landing.
    private(set) var landing: Date?
    /// Meters along the way. Gaps count as a straight line.
    private(set) var distance = 0.0
    /// In m/s.
    private(set) var topSpeed: Double?
    /// Meters above sea level.
    private(set) var highest: Double?

    private struct Point: Codable, Equatable, Sendable {
        var time: Date
        var latitude, longitude: Double
        var sawBefore: Bool
    }
    private var last: Point?
    /// The first fix of a change that the next fix has to confirm.
    private var candidate: Point?

    /// In m/s. Faster than cars, and about where airliners lift off.
    static let flyingSpeed = 65.0
    /// Slower than any airliner flies.
    static let landedSpeed = 40.0
    /// After a longer gap the moment of a change is unknown.
    private static let longestGap = 60.0
    /// No flight lasts longer, so an older one is over.
    private static let longestFlight = 20 * 3600.0
    /// In m/s. A faster move between two fixes is a GPS error.
    private static let fastestMove = 400.0

    /// Seconds in the air, or nil when the app missed the landing.
    func duration(at now: Date) -> Double? {
        guard let start else { return nil }
        switch phase {
        case .ground: return nil
        case .flying: return max(0, now.timeIntervalSince(start))
        case .landed: return landing.map { max(0, $0.timeIntervalSince(start)) }
        }
    }

    /// For when there is no GPS during takeoff.
    mutating func takeOff(at time: Date) {
        self = FlightTrip()
        (phase, start, sawTakeoff) = (.flying, time, true)
    }

    mutating func add(_ fix: FlightFix) {
        guard let speed = fix.speed else { return }
        if let last, fix.time <= last.time { return }
        if phase == .flying, let start, fix.time.timeIntervalSince(last?.time ?? start) > Self.longestFlight { self = FlightTrip() }
        let gap = last.map { fix.time.timeIntervalSince($0.time) }
        let point = Point(time: fix.time, latitude: fix.latitude, longitude: fix.longitude,
                          sawBefore: gap.map { $0 <= Self.longestGap } ?? false)
        switch phase {
        case .ground, .landed:
            if speed < Self.flyingSpeed {
                candidate = nil
            } else if let first = candidate {
                self = FlightTrip()
                (phase, start, sawTakeoff) = (.flying, first.time, first.sawBefore)
                last = first
                extend(to: point, fix: fix, speed: speed)
            } else {
                candidate = point
            }
        case .flying:
            extend(to: point, fix: fix, speed: speed)
            // A takeoff marked by hand may come before the plane is fast.
            if speed >= Self.landedSpeed || topSpeed ?? 0 < Self.flyingSpeed {
                candidate = nil
            } else if let first = candidate {
                phase = .landed
                landing = first.sawBefore ? first.time : nil
                candidate = nil
            } else {
                candidate = point
            }
        }
        last = point
    }

    private mutating func extend(to point: Point, fix: FlightFix, speed: Double) {
        if let last {
            let step = Globe.distance(from: (last.latitude, last.longitude), to: fix.place)
            if step <= Self.fastestMove * point.time.timeIntervalSince(last.time) { distance += step }
        }
        topSpeed = max(topSpeed ?? 0, speed)
        if let altitude = fix.altitude { highest = max(highest ?? altitude, altitude) }
    }
}

/// "3 h 05 min", for a flight or the time left.
func formatDuration(_ seconds: Double?) -> String {
    guard let seconds, seconds.isFinite else { return noReading }
    let minutes = Int(max(0, seconds) / 60)
    return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60)) min"
}
