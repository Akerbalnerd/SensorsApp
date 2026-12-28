import Foundation
import Testing
@testable import SensorsApp

struct FlightMathTests {
    @Test func standardAtmosphere() throws {
        #expect(abs(try #require(StandardAir.altitude(pressure: 1013.25))) < 0.01)
        // 8,000 ft, the usual limit for a cabin.
        #expect(abs(try #require(StandardAir.altitude(pressure: 752.6)) - 2438) < 5)
        #expect(StandardAir.altitude(pressure: 0) == nil)
        #expect(abs(StandardAir.pressure(altitude: 11_000) - 226.3) < 0.5)
        #expect(abs(StandardAir.pressure(altitude: 12_000) - 193.3) < 0.5)
        #expect(StandardAir.temperature(altitude: 12_000) == -56.5)
        #expect(abs(StandardAir.speedOfSound(altitude: 0) - 340.3) < 0.2)
        #expect(abs(StandardAir.speedOfSound(altitude: 11_000) - 295.1) < 0.2)
    }

    @Test func distancesOnTheGlobe() {
        let (london, newYork) = ((latitude: 51.4706, longitude: -0.4619), (latitude: 40.6399, longitude: -73.7787))
        #expect(abs(Globe.distance(from: london, to: newYork) - 5_540_000) < 15_000)
        #expect(abs(Globe.bearing(from: london, to: newYork) - 288) < 1)
        // Across the date line.
        #expect(abs(Globe.distance(from: (0, 179.5), to: (0, -179.5)) - 111_195) < 10)
        #expect(abs(Globe.bearing(from: (0, 179.5), to: (0, -179.5)) - 90) < 0.01)
        #expect(abs(Globe.horizon(altitude: 11_000) - 374_500) < 500)
        #expect(Globe.horizon(altitude: -5) == 0)
    }

    @Test func units() {
        #expect(abs(AltitudeUnit.feet.convert(meters: 3048) - 10_000) < 0.001)
        #expect(abs(AltitudeUnit.feet.convert(climb: 5.08) - 1000) < 0.001)
        #expect(formatDuration(3 * 3600 + 5 * 60 + 59) == "3 h 05 min")
        #expect(formatDuration(59 * 60) == "59 min")
        #expect(formatDuration(nil) == noReading)
    }

    @Test func slopeNeedsEnoughTimeAndStartsOverAfterAGap() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var slope = RollingSlope(window: 20, minimumSpan: 8)
        for second in 0..<8 { slope.add(100 + 3 * Double(second), at: start + Double(second)) }
        #expect(slope.slope == nil)
        for second in 8..<40 { slope.add(100 + 3 * Double(second), at: start + Double(second)) }
        #expect(abs(try #require(slope.slope) - 3) < 1e-9)
        slope.add(9000, at: start + 100)
        #expect(slope.slope == nil)
    }

    @Test func bankFromATurnThroughNorth() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var turn = BankEstimator()
        // At 230 m/s, a 25° bank turns 1.139° a second.
        for second in 0..<12 {
            turn.add(course: (355 + 1.139 * Double(second)).truncatingRemainder(dividingBy: 360), at: start + Double(second))
        }
        #expect(abs(try #require(turn.bank(speed: 230)) - 25) < 0.1)
    }
}

struct BumpMeterTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func findsUpWhateverWayThePhoneLies() {
        let up = BumpMeter.vertical(acceleration: Vector(x: 0, y: 0, z: 0.3), gravity: Vector(x: 0, y: 0, z: -1))
        #expect(abs(up - 0.3) < 1e-9)
        let upright = BumpMeter.vertical(acceleration: Vector(x: 0.2, y: -0.3, z: 0), gravity: Vector(x: 0, y: -1, z: 0))
        #expect(abs(upright + 0.3) < 1e-9)
    }

    @Test func remembersTheStrongestBump() {
        var meter = BumpMeter()
        for tick in 0..<300 {
            meter.add(vertical: tick == 50 ? -0.3 : 0.01, rotation: 0.02, at: start + Double(tick) / 10)
            if tick == 100 { #expect(meter.roughness == .bumpy) }
        }
        #expect(meter.roughness == .smooth)
        #expect(meter.strongest == 0.3)
        #expect(meter.trace.count == BumpMeter.plotLength)
    }

    @Test func pickingUpThePhoneIsNotABump() {
        var meter = BumpMeter()
        for tick in 0..<200 {
            // It jolts just before it turns.
            let isLifted = (100..<110).contains(tick)
            meter.add(vertical: isLifted ? 0.8 : 0.01, rotation: tick >= 105 && isLifted ? 2 : 0.02, at: start + Double(tick) / 10)
            if tick == 115 { #expect(meter.isHandled && meter.level == nil) }
        }
        #expect(!meter.isHandled)
        #expect(meter.strongest == 0.01)
    }
}

struct FlightTripTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    /// Flies east along the equator.
    private func fix(_ seconds: Double, speed: Double?, meters: Double = 0, altitude: Double? = nil) -> FlightFix {
        FlightFix(time: start + seconds, latitude: 0, longitude: meters / Globe.radius * 180 / .pi,
                  altitude: altitude, speed: speed, course: 90)
    }

    @Test func followsAWholeFlight() throws {
        var trip = FlightTrip()
        var meters = 0.0
        for second in 0..<1000 {
            let time = Double(second)
            let speed = switch second {
            case ..<100: 5.0
            case ..<900: 200.0
            default: 20.0
            }
            meters += speed
            trip.add(fix(time, speed: speed, meters: meters, altitude: second == 500 ? 9000 : 100))
            if second == 100 { #expect(trip.phase == .ground) } // One fast fix could be an error.
            if second == 500 { #expect(trip.phase == .flying) }
        }
        #expect(trip.phase == .landed)
        #expect(trip.sawTakeoff)
        #expect(trip.duration(at: start + 5000) == 800)
        #expect(trip.topSpeed == 200)
        #expect(trip.highest == 9000)
        #expect(abs(trip.distance - 160_000) < 300)
    }

    @Test func gapsCountAsAStraightLine() {
        var trip = FlightTrip()
        for second in 0..<10 { trip.add(fix(Double(second), speed: 200, meters: 200 * Double(second))) }
        #expect(trip.phase == .flying)
        #expect(!trip.sawTakeoff)
        trip.add(fix(3609, speed: nil, meters: 5))
        trip.add(fix(3609, speed: 200, meters: 721_800))
        #expect(abs(trip.distance - 721_800) < 1)
        // A jump that no plane can make.
        trip.add(fix(3610, speed: 200, meters: 900_000))
        #expect(abs(trip.distance - 721_800) < 1)
    }

    @Test func aMissedLandingHasNoTime() {
        var trip = FlightTrip()
        for second in 0..<10 { trip.add(fix(Double(second), speed: 200, meters: 200 * Double(second))) }
        trip.add(fix(4000, speed: 3, meters: 700_000))
        trip.add(fix(4001, speed: 3, meters: 700_003))
        #expect(trip.phase == .landed)
        #expect(trip.landing == nil)
        #expect(trip.duration(at: start + 9000) == nil)
        // The next flight starts from zero.
        for second in 8000..<8003 { trip.add(fix(Double(second), speed: 100, meters: 700_000 + 100 * Double(second - 8000))) }
        #expect(trip.phase == .flying)
        #expect(trip.distance < 300)
    }

    @Test func takeoffMarkedByHandSurvivesARollingStart() {
        var trip = FlightTrip()
        trip.takeOff(at: start)
        for second in 1..<20 { trip.add(fix(Double(second), speed: 30)) }
        #expect(trip.phase == .flying)
        #expect(trip.duration(at: start + 60) == 60)
    }

    @Test func survivesSaving() throws {
        var trip = FlightTrip()
        for second in 0..<10 { trip.add(fix(Double(second), speed: 200, meters: 200 * Double(second), altitude: 5000)) }
        #expect(try JSONDecoder().decode(FlightTrip.self, from: JSONEncoder().encode(trip)) == trip)
    }

    @Test func anOldFlightIsOver() {
        var trip = FlightTrip()
        for second in 0..<10 { trip.add(fix(Double(second), speed: 200, meters: 200 * Double(second))) }
        trip.add(fix(30 * 3600, speed: 1))
        #expect(trip.phase == .ground)
    }
}

struct AirportsTests {
    @Test func readsTheStoredList() async throws {
        let airports = try #require(await Airports.load())
        #expect(airports.all.count > 7000)
        #expect(airports.all.allSatisfy { abs($0.latitude) <= 90 && abs($0.longitude) <= 180 })
        #expect(airports["LHR"]?.timeZone == "Europe/London")
        #expect(airports.matching("ist").first?.code == "IST")
        #expect(airports.matching("sao paulo").contains { $0.code == "GRU" })
        #expect(airports.matching("  ").isEmpty)
        let nearest = try #require(airports.nearest(to: (51.48, -0.45)))
        #expect(nearest.airport.code == "LHR" && nearest.distance < 2000)
    }
}
