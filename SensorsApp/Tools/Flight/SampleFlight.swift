#if targetEnvironment(simulator)
import Foundation

/// A made-up flight from London toward New York, because the simulator can't fly. It starts just before takeoff.
enum SampleFlight {
    static func fix(after seconds: Double, at time: Date) -> FlightFix {
        let speed = min(245, 50 + 2 * seconds)
        let climbing = max(0, seconds - 8)
        // Meters covered, first while speeding up and then at a steady speed.
        let fastAfter = 97.5
        let covered = seconds < fastAfter
            ? 50 * seconds + seconds * seconds : 50 * fastAfter + fastAfter * fastAfter + 245 * (seconds - fastAfter)
        // Gentle turns, so there is some bank to show.
        return FlightFix(time: time, latitude: 51.47, longitude: -0.46 - covered / 69_300,
                         altitude: 25 + min(11_000, 11 * climbing), speed: speed, course: 270 + 12 * sin(seconds / 12))
    }

    /// In hPa. The cabin climbs slower than the plane and stops at 2,100 m.
    static func cabinPressure(after seconds: Double) -> Double {
        StandardAir.pressure(altitude: min(2100, 25 + 2 * max(0, seconds - 8)))
    }
}
#endif
