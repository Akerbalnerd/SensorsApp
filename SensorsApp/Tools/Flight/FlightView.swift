import SwiftUI

struct FlightView: View {
    @Environment(Sensors.self) private var sensors
    @Environment(FlightSession.self) private var flight
    @State private var isChoosing = false

    var body: some View {
        List {
            Section {
                speed
                SampleNote()
            }
            plane
            CabinSection()
            BumpSection()
            trip
            destination
        }
        .monospacedDigit()
        .toolStyle(title: "Flight")
        .needsSensors([.location, .fusedMotion])
        .task { await flight.loadAirports() }
        .sheet(isPresented: $isChoosing) { AirportPicker() }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { options } }
    }

    private var speed: some View {
        BigReading(
            value: format(flight.current?.speed.map(sensors.speedUnit.convert), decimals: 0),
            unit: sensors.speedUnit.rawValue, caption: speedCaption)
    }

    private var speedCaption: String {
        guard let fix = flight.current else {
            if sensors.location.isDenied || sensors.location.isApproximate { return sensors.speedCaption }
            return "No GPS. Hold the iPhone close to a window. The first fix can take several minutes."
        }
        guard let course = fix.course else { return "Speed over the ground" }
        return "Over the ground, heading \(format(course, decimals: 0, unit: "°")) \(compassPoint(course))"
    }

    private var plane: some View {
        let altitude = flight.current?.altitude
        return Section {
            LabeledContent("GPS altitude", value: flight.altitudeUnit.text(altitude))
            LabeledContent("Climb", value: flight.altitudeUnit.text(climb: flight.climb))
            LabeledContent("Bank", value: bank)
            LabeledContent("Horizon is", value: sensors.speedUnit.distanceText(altitude.map(Globe.horizon)))
            LabeledContent("Outside air, estimated", value: format(
                altitude.map(StandardAir.temperature), decimals: 0, unit: "°C"))
            LabeledContent("Compared with sound", value: soundShare)
            if let nearest = flight.nearest {
                LabeledContent("Nearest airport") {
                    VStack(alignment: .trailing) {
                        Text("\(nearest.airport.shortName), \(nearest.airport.countryName)")
                        if let fix = flight.fix {
                            let direction = compassPoint(Globe.bearing(from: fix.place, to: nearest.airport.place))
                            Text("\(sensors.speedUnit.distanceText(nearest.distance)) \(direction)").font(.footnote)
                        }
                    }
                    .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("Plane")
        } footer: {
            Text("The seat screen may show another altitude, because planes measure it by air pressure.")
        }
    }

    private var bank: String {
        guard let bank = flight.bank else { return noReading }
        return abs(bank) < 2 ? "Level" : "\(format(abs(bank), decimals: 0, unit: "°")) \(bank > 0 ? "right" : "left")"
    }

    private var soundShare: String {
        guard let fix = flight.current, let speed = fix.speed, let altitude = fix.altitude else { return noReading }
        return format(speed / StandardAir.speedOfSound(altitude: altitude) * 100, decimals: 0, unit: "%")
    }

    private var trip: some View {
        let trip = flight.trip
        return Section {
            switch trip.phase {
            case .ground:
                Text("Starts by itself at takeoff.").foregroundStyle(.secondary)
            case .flying, .landed:
                LabeledContent(trip.sawTakeoff ? "Time in the air" : "Followed for",
                               value: formatDuration(trip.duration(at: sensors.second)))
                if let start = trip.start {
                    LabeledContent(trip.sawTakeoff ? "Took off" : "First seen in the air",
                                   value: start.formatted(date: .omitted, time: .shortened))
                }
                if trip.phase == .landed {
                    LabeledContent("Landed", value: trip.landing?.formatted(date: .omitted, time: .shortened) ?? noReading)
                }
                LabeledContent("Distance flown", value: sensors.speedUnit.distanceText(trip.distance))
                LabeledContent("Top speed", value: format(
                    trip.topSpeed.map(sensors.speedUnit.convert), decimals: 0, unit: sensors.speedUnit.rawValue))
                LabeledContent("Highest", value: flight.altitudeUnit.text(trip.highest))
            }
        } header: {
            Text("This flight")
        } footer: {
            Text("Measuring pauses while the iPhone is locked, unless a Live Activity is on. The screen stays on while the app is open, so bring a charger.")
        }
    }

    private var destination: some View {
        Section {
            Button {
                isChoosing = true
            } label: {
                LabeledContent("Destination", value: flight.destination.map { "\($0.shortName) (\($0.code))" } ?? "Choose")
            }
            .disabled(flight.airports == nil)
            if let destination = flight.destination {
                LabeledContent("Distance left", value: sensors.speedUnit.distanceText(flight.distanceLeft))
                LabeledContent("Time left, at least", value: formatDuration(
                    flight.arrival.map { max(0, $0.timeIntervalSince(sensors.second)) }))
                LabeledContent("Arrival, local time", value: destination.localTime(flight.arrival))
                LabeledContent("Time there now", value: destination.localTime(sensors.second))
            }
        } header: {
            Text("Destination")
        } footer: {
            Text("A straight line at the current speed. The real route and the approach take longer.")
        }
    }

    private var options: some View {
        @Bindable var sensors = sensors
        @Bindable var flight = flight
        return Menu("Options", systemImage: "slider.horizontal.3") {
            Picker("Speed unit", selection: $sensors.speedUnit) {
                ForEach(SpeedUnit.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Altitude unit", selection: $flight.altitudeUnit) {
                ForEach(AltitudeUnit.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            if flight.trip.phase != .flying {
                Button("Took off now", systemImage: "airplane.departure") { flight.takeOffNow() }
            }
            Button("Reset flight", systemImage: "arrow.counterclockwise", role: .destructive) { flight.reset() }
        }
    }
}

private struct CabinSection: View {
    @Environment(Sensors.self) private var sensors
    @Environment(FlightSession.self) private var flight

    var body: some View {
        let pressure = flight.cabinPressure
        Section {
            LabeledContent("Cabin altitude", value: flight.altitudeUnit.text(flight.cabinAltitude))
            LabeledContent("Cabin climb", value: flight.altitudeUnit.text(climb: flight.cabinClimb))
            LabeledContent("Highest cabin altitude", value: flight.altitudeUnit.text(flight.highestCabin))
            LabeledContent("Cabin pressure", value: format(pressure, decimals: 0, unit: "hPa"))
            LabeledContent("Compared with sea level", value: format(
                pressure.map { $0 / StandardAir.seaLevelPressure * 100 }, decimals: 0, unit: "%"))
            LabeledContent("Outside pressure, estimated", value: format(
                flight.current?.altitude.map(StandardAir.pressure), decimals: 0, unit: "hPa"))
        } header: {
            Text("Cabin")
        } footer: {
            Text(sensors.motion.isDenied
                ? "Motion & Fitness access is off for this app in Settings."
                : "The cabin feels like standing outdoors at this altitude. When it goes down, swallow or yawn to clear your ears.")
        }
    }
}

/// Its own view, because it redraws ten times a second.
private struct BumpSection: View {
    @Environment(FlightSession.self) private var flight

    var body: some View {
        let bumps = flight.bumps
        Section {
            LabeledContent("Last 10 seconds", value: bumps.isHandled
                ? "Phone is moving" : bumps.roughness?.rawValue ?? noReading)
            HistoryPlot(values: bumps.trace, range: -0.5...0.5, capacity: BumpMeter.plotLength,
                        label: "Up and down acceleration")
            LabeledContent("Strongest bump", value: format(bumps.strongest, unit: "g"))
        } header: {
            Text("Bumps")
        } footer: {
            Text("Lay the iPhone on the tray table. The graph spans half a g up and down. The words are a rough guide, not the scale pilots use.")
        }
    }
}

extension Airport {
    func localTime(_ date: Date?) -> String {
        guard let date, let zone = TimeZone(identifier: timeZone) else { return noReading }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }
}

extension SpeedUnit {
    /// In the distance unit that goes with the speed unit.
    func distanceText(_ meters: Double?) -> String {
        switch self {
        case .kilometersPerHour, .metersPerSecond: format(meters.map { $0 / 1000 }, decimals: 0, unit: "km")
        case .milesPerHour: format(meters.map { $0 / 1609.344 }, decimals: 0, unit: "mi")
        case .knots: format(meters.map { $0 / 1852 }, decimals: 0, unit: "nmi")
        }
    }
}

extension AltitudeUnit {
    func text(_ meters: Double?) -> String {
        // GPS and the barometer aren't good to the last foot.
        let value = meters.map { convert(meters: $0) }
        return format(value.map { self == .feet ? ($0 / 10).rounded() * 10 : $0 }, decimals: 0, unit: rawValue)
    }

    func text(climb metersPerSecond: Double?) -> String {
        let value = metersPerSecond.map { convert(climb: $0) }
        return self == .feet
            ? format(value.map { ($0 / 50).rounded() * 50 }, decimals: 0, unit: climbUnit)
            : format(value, decimals: 1, unit: climbUnit)
    }
}
