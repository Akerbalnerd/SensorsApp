import Foundation

/// Times a run from standstill to a target speed, using GPS speed.
///
/// GPS gives about one speed a second, so the moments of starting and of reaching the target are worked out between readings.
struct SprintTimer: Sendable, Equatable {
    enum Phase: Equatable, Sendable {
        /// Moving, and not timing.
        case waitingForStop
        /// Standing still. The next start begins a run.
        case ready
        case running(since: Date)
        case finished(seconds: Double)
    }

    /// In m/s.
    var target: Double {
        didSet { if target != oldValue { reset() } }
    }
    private(set) var phase = Phase.waitingForStop
    private var previous: (time: Date, speed: Double)?
    private var lastStop: Date?
    private var start: Date?

    /// Below this GPS can't tell moving from standing.
    private static let still = 0.5
    /// A longer gap between readings makes the time worthless.
    private static let longestGap = 3.0

    init(target: Double) { self.target = target }

    static func == (a: Self, b: Self) -> Bool { a.phase == b.phase && a.target == b.target }

    mutating func reset() {
        phase = .waitingForStop
        (previous, lastStop, start) = (nil, nil, nil)
    }

    mutating func add(speed: Double, at time: Date) {
        if let previous {
            guard time > previous.time else { return }
            if time.timeIntervalSince(previous.time) > Self.longestGap { reset() }
        }
        defer { previous = (time, speed) }

        if speed < Self.still {
            // A finished time stays on screen until the next run starts.
            if case .finished = phase {} else { phase = .ready }
            (lastStop, start) = (time, nil)
            return
        }
        if start == nil, let stopped = lastStop, let previous {
            if previous.speed < Self.still {
                // Provisional: improved below with the next reading.
                start = Self.crossing(from: (stopped, 0), to: (time, speed), at: 0)
                phase = .running(since: stopped)
            }
        } else if let previous, let stopped = lastStop, case .running(let since) = phase, since == stopped {
            // Follow the speed line back to zero, which is where the car started moving.
            let growth = (speed - previous.speed) / time.timeIntervalSince(previous.time)
            if growth > 0 {
                let guess = previous.time.addingTimeInterval(-previous.speed / growth)
                start = min(max(guess, stopped), previous.time)
            }
            phase = .running(since: start ?? stopped)
            lastStop = nil
        }
        if let start, let previous, case .running = phase, speed >= target {
            let end = Self.crossing(from: previous, to: (time, speed), at: target)
            phase = .finished(seconds: max(0, end.timeIntervalSince(start)))
            (self.start, lastStop) = (nil, nil)
        }
    }

    private static func crossing(from a: (time: Date, speed: Double), to b: (time: Date, speed: Double), at speed: Double) -> Date {
        guard b.speed > a.speed else { return b.time }
        let share = min(1, max(0, (speed - a.speed) / (b.speed - a.speed)))
        return a.time.addingTimeInterval(b.time.timeIntervalSince(a.time) * share)
    }
}

/// Acceleration in the car's directions, in g.
struct CarForce: Equatable, Sendable {
    /// Positive when speeding up.
    var forward: Double
    /// Positive to the right.
    var right: Double

    var strength: Double { hypot(forward, right) }

    /// From the phone's acceleration and gravity in its own axes. The screen has to face the back of the car,
    /// or the phone lie flat with its top toward the front.
    init(acceleration a: Vector, gravity g: Vector) {
        let size = max(0.001, (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot())
        let up = (x: -g.x / size, y: -g.y / size, z: -g.z / size)
        // Upright, the back of the phone looks ahead. Flat, its top edge does.
        let ahead = abs(up.z) > 0.75 ? (x: 0.0, y: 1.0, z: 0.0) : (x: 0.0, y: 0.0, z: -1.0)
        let rise = ahead.x * up.x + ahead.y * up.y + ahead.z * up.z
        let level = (x: ahead.x - rise * up.x, y: ahead.y - rise * up.y, z: ahead.z - rise * up.z)
        let length = max(0.001, (level.x * level.x + level.y * level.y + level.z * level.z).squareRoot())
        let f = (x: level.x / length, y: level.y / length, z: level.z / length)
        let r = (x: f.y * up.z - f.z * up.y, y: f.z * up.x - f.x * up.z, z: f.x * up.y - f.y * up.x)
        forward = a.x * f.x + a.y * f.y + a.z * f.z
        right = a.x * r.x + a.y * r.y + a.z * r.z
    }

    init(forward: Double, right: Double) { (self.forward, self.right) = (forward, right) }

    /// Moves part of the way to a newer value, which leaves out bumps and engine vibration.
    func eased(to new: CarForce, by share: Double) -> CarForce {
        CarForce(forward: forward + (new.forward - forward) * share, right: right + (new.right - right) * share)
    }
}
