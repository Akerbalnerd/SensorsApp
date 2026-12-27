import SwiftUI

/// The sensors that use noticeable power. They run only while something on screen, or a recording, needs them.
/// The barometer, step counter and activity always run, because they count from when the app opened and use very little.
struct SensorNeeds: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let location = SensorNeeds(rawValue: 1)
    static let heading = SensorNeeds(rawValue: 2)
    /// Motion that iOS combines from several sensors.
    static let fusedMotion = SensorNeeds(rawValue: 4)
    static let rawMotion = SensorNeeds(rawValue: 8)
    /// Battery, proximity, sound level and the like.
    static let device = SensorNeeds(rawValue: 16)

    static let single: [SensorNeeds] = [.location, .heading, .fusedMotion, .rawMotion, .device]

    init(rawValue: Int) { self.rawValue = rawValue }

    init(_ readings: [Reading]) {
        self = readings.reduce(into: []) { $0.formUnion($1.group.needs) }
    }
}

extension ReadingGroup {
    var needs: SensorNeeds {
        switch self {
        case .speed, .position: .location
        // True north depends on where you are.
        case .compass: [.location, .heading]
        case .fused: .fusedMotion
        case .raw: .rawMotion
        case .barometer, .steps: []
        case .device: .device
        }
    }
}

extension DisplayMode {
    /// What a look shows besides the readings on the page.
    var needs: SensorNeeds {
        switch self {
        case .standard: []
        case .lcars: .fusedMotion // The plot.
        case .tricorder: [.location, .heading, .fusedMotion] // The lights and the plot.
        case .trail: .location // The scenery.
        case .terminal: SensorNeeds(Reading.allCases)
        }
    }
}

extension View {
    /// Keeps these sensors running while the view is on screen.
    func needsSensors(_ needs: SensorNeeds) -> some View { modifier(NeedsSensors(needs: needs)) }
}

private struct NeedsSensors: ViewModifier {
    let needs: SensorNeeds
    @Environment(Sensors.self) private var sensors
    @State private var id = UUID()
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                isVisible = true
                sensors.request(needs, for: id)
            }
            .onDisappear {
                isVisible = false
                sensors.request([], for: id)
            }
            .onChange(of: needs) { if isVisible { sensors.request(needs, for: id) } }
    }
}
