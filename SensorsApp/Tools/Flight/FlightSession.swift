import Foundation
import Observation

/// What the Flight page shows. It measures whenever GPS or motion is on, so also on the pages that show those.
@MainActor
@Observable
final class FlightSession {
    /// The latest fix, however old.
    private(set) var fix: FlightFix?
    /// The latest fix while it is recent enough to count as now.
    private(set) var current: FlightFix?
    private(set) var trip = FlightTrip()
    /// Climb of the plane in m/s, from GPS.
    private(set) var climb: Double?
    /// In degrees, positive to the right.
    private(set) var bank: Double?
    /// In hPa.
    private(set) var cabinPressure: Double?
    /// Climb of the cabin's air pressure in m/s of altitude.
    private(set) var cabinClimb: Double?
    private(set) var highestCabin: Double?
    private(set) var bumps = BumpMeter()

    private(set) var airports: Airports?
    private(set) var nearest: (airport: Airport, distance: Double)?
    private(set) var destination: Airport?
    /// Worked out at the latest fix in the air, so it still counts down when GPS drops out.
    private(set) var arrival: Date?

    var altitudeUnit: AltitudeUnit {
        didSet { defaults.set(altitudeUnit.rawValue, forKey: "altitudeUnit") }
    }

    var cabinAltitude: Double? { cabinPressure.flatMap(StandardAir.altitude) }

    @ObservationIgnored private var altitudes = RollingSlope(window: 20, minimumSpan: 8)
    @ObservationIgnored private var cabinAltitudes = RollingSlope(window: 30, minimumSpan: 15, longestGap: 5)
    @ObservationIgnored private var turns = BankEstimator()
    @ObservationIgnored private var lastSecond: Date?
    @ObservationIgnored private var lastSearch = Date.distantPast
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private let defaults: UserDefaults
    #if targetEnvironment(simulator)
    @ObservationIgnored private let sampleStart = Date.now
    #endif

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        altitudeUnit = defaults.string(forKey: "altitudeUnit").flatMap(AltitudeUnit.init) ?? .feet
        #if !targetEnvironment(simulator)
        // A flight goes on if iOS closed the app in the meantime.
        if let data = defaults.data(forKey: "flightTrip"), let saved = try? JSONDecoder().decode(FlightTrip.self, from: data) {
            trip = saved
        }
        #endif
    }

    func reset() {
        trip = FlightTrip()
        bumps.reset()
        highestCabin = nil
        updateArrival()
        save()
    }

    func takeOffNow() {
        reset()
        trip.takeOff(at: .now)
        save()
    }

    /// The list takes some memory, so it is read when the page first opens.
    func loadAirports() async {
        guard airports == nil, let loaded = await Airports.load() else { return }
        airports = loaded
        destination = defaults.string(forKey: "flightDestination").flatMap { loaded[$0] }
        updateArrival()
    }

    func choose(_ airport: Airport?) {
        destination = airport
        arrival = nil
        defaults.set(airport?.code, forKey: "flightDestination")
        updateArrival()
    }

    /// Meters to the destination from the latest fix.
    var distanceLeft: Double? {
        guard let destination, let fix else { return nil }
        return Globe.distance(from: fix.place, to: destination.place)
    }

    func refresh(from sensors: Sensors) {
        if let motion = sensors.motion.fused {
            let turn = motion.rotationRate
            bumps.add(vertical: BumpMeter.vertical(acceleration: motion.userAcceleration, gravity: motion.gravity),
                      rotation: (turn.x * turn.x + turn.y * turn.y + turn.z * turn.z).squareRoot(), at: sensors.now)
        }
        // GPS and the barometer give about one reading a second.
        guard sensors.second != lastSecond else { return }
        lastSecond = sensors.second
        updateCabin(pressure: newPressure(from: sensors), at: sensors.second)
        if let new = newFix(from: sensors), new.time != fix?.time { add(new) }
        let isRecent = fix.map { sensors.second.timeIntervalSince($0.time) < 10 } ?? false
        let current = isRecent ? fix : nil
        if current != self.current { self.current = current }
        if !isRecent {
            if climb != nil { climb = nil }
            if bank != nil { bank = nil }
        }
    }

    private func newFix(from sensors: Sensors) -> FlightFix? {
        #if targetEnvironment(simulator)
        return SampleFlight.fix(after: sensors.second.timeIntervalSince(sampleStart), at: sensors.second)
        #else
        guard let location = sensors.location.location, let place = location.validCoordinate else { return nil }
        return FlightFix(time: location.timestamp, latitude: place.latitude, longitude: place.longitude,
                         altitude: location.validAltitude, speed: location.speed.validReading,
                         course: location.course.validReading)
        #endif
    }

    private func newPressure(from sensors: Sensors) -> Double? {
        #if targetEnvironment(simulator)
        return SampleFlight.cabinPressure(after: sensors.second.timeIntervalSince(sampleStart))
        #else
        return sensors.motion.barometer.pressure
        #endif
    }

    private func add(_ new: FlightFix) {
        fix = new
        var trip = trip
        trip.add(new)
        let hasNewPhase = trip.phase != self.trip.phase
        if trip != self.trip { self.trip = trip }

        if let altitude = new.altitude { altitudes.add(altitude, at: new.time) }
        climb = altitudes.slope
        if let course = new.course, let speed = new.speed, speed >= FlightTrip.landedSpeed {
            turns.add(course: course, at: new.time)
            bank = turns.bank(speed: speed)
        } else {
            turns.reset()
            bank = nil
        }
        updateArrival()
        if let airports, abs(new.time.timeIntervalSince(lastSearch)) >= 10 {
            lastSearch = new.time
            nearest = airports.nearest(to: new.place)
        }
        if hasNewPhase || trip.phase == .flying && new.time.timeIntervalSince(lastSave) > 30 { save() }
    }

    private func updateCabin(pressure: Double?, at time: Date) {
        if pressure != cabinPressure { cabinPressure = pressure }
        if let altitude = cabinAltitude {
            cabinAltitudes.add(altitude, at: time)
            if altitude > highestCabin ?? -.infinity { highestCabin = altitude }
        }
        let climb = cabinAltitudes.slope
        if climb != cabinClimb { cabinClimb = climb }
    }

    private func updateArrival() {
        guard destination != nil, trip.phase == .flying else { return arrival = nil }
        // Without a usable speed the last estimate still stands.
        guard let fix, let speed = fix.speed, speed >= FlightTrip.flyingSpeed, let distanceLeft else { return }
        arrival = fix.time.addingTimeInterval(distanceLeft / speed)
    }

    private func save() {
        lastSave = fix?.time ?? .now
        defaults.set(try? JSONEncoder().encode(trip), forKey: "flightTrip")
    }
}
