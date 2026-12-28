import Foundation
import Testing
@testable import SensorsApp

@MainActor
struct LiveReadingsTests {
    private let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: "LiveReadingsTests-\(UUID().uuidString)")!
    }

    @Test func choosingAReadingAgainSwapsTheTwo() {
        let live = LiveReadings(defaults: defaults)
        #expect(live.slots == [.reading(.speed), .reading(.altitude), .flight(.climb), .reading(.cabinAltitude)])
        live.choose(.reading(.altitude), for: 0)
        #expect(live.slots == [.reading(.altitude), .reading(.speed), .flight(.climb), .reading(.cabinAltitude)])
    }

    @Test func theMainReadingIsNeverEmpty() {
        let live = LiveReadings(defaults: defaults)
        live.choose(nil, for: 0)
        live.choose(nil, for: 2)
        live.choose(.reading(.speed), for: 2)
        #expect(live.slots == [.reading(.speed), .reading(.altitude), nil, .reading(.cabinAltitude)])
    }

    @Test func choicesAreSaved() {
        let live = LiveReadings(defaults: defaults)
        live.choose(.flight(.timeLeft), for: 0)
        live.choose(nil, for: 1)
        #expect(LiveReadings(defaults: defaults).slots == live.slots)
    }

    @Test func unknownSavedReadingsAreSkipped() {
        defaults.set(["removed", "pressure"], forKey: "liveActivityReadings")
        #expect(LiveReadings(defaults: defaults).slots == [.reading(.speed), .reading(.pressure), nil, nil])
    }

    @Test func gpsRunsWhateverIsChosen() {
        let live = LiveReadings(defaults: defaults)
        for slot in 1..<LiveReadings.slotCount { live.choose(nil, for: slot) }
        live.choose(.reading(.pressure), for: 0)
        #expect(live.needs == .location)
        live.choose(.flight(.bumps), for: 1)
        #expect(live.needs == [.location, .fusedMotion])
    }

    @Test func everyMetricHasItsOwnNameAndIdentifier() {
        let metrics = LiveMetric.sections.flatMap(\.metrics)
        #expect(Set(metrics.map(\.title)).count == metrics.count)
        #expect(metrics.allSatisfy { LiveMetric(id: $0.id) == $0 })
        #expect(metrics.allSatisfy { $0.shortTitle.count <= 14 })
    }

    @Test func unitsComeOffNumbersOnly() {
        #expect(LiveMetric.split("890.2 km/h") == ("890.2", "km/h"))
        #expect(LiveMetric.split("± 5 m") == ("± 5", "m"))
        #expect(LiveMetric.split("3 s ago") == ("3", "s ago"))
        #expect(LiveMetric.split("317°") == ("317°", ""))
        #expect(LiveMetric.split("Light bumps") == ("Light bumps", ""))
        #expect(LiveMetric.split(noReading) == (noReading, ""))
    }

    @Test func axesBecomeOneStrength() {
        #expect(LiveMetric.singleText(ReadingValue(Vector(x: 3, y: -4, z: 0), unit: "g")) == "5.00 g")
        #expect(LiveMetric.singleText(ReadingValue(nil as Vector?, unit: "g")) == noReading)
        #expect(LiveMetric.singleText(ReadingValue("Walking")) == "Walking")
    }

    @Test func aFullStateFitsInALiveActivity() throws {
        let item = LiveItem(title: "Magnetic north", symbol: "location.north.line", value: "In a vehicle, stopped",
                            unit: "steps/s", clock: .until(.now))
        let state = ReadingsActivity.ContentState(main: item, extras: [item, item, item])
        #expect(try JSONEncoder().encode(state).count < 4096)
    }
}
