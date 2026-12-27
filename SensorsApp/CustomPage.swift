import Foundation
import Observation

/// The readings on the custom page, in order. Saved between launches.
@MainActor
@Observable
final class CustomPage {
    private(set) var readings: [Reading] {
        didSet { defaults.set(readings.map(\.rawValue), forKey: Self.key) }
    }

    private static let key = "customPage"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        readings = defaults.stringArray(forKey: Self.key)?.compactMap(Reading.init)
            ?? [.speed, .trueHeading, .altitude, .userAcceleration]
    }

    func contains(_ reading: Reading) -> Bool { readings.contains(reading) }

    /// Puts a reading where `target` is now, or at the end. A reading already on the page moves there.
    func place(_ reading: Reading, at target: Reading? = nil) {
        guard reading != target else { return }
        var updated = readings
        let index = target.flatMap { updated.firstIndex(of: $0) }
        updated.removeAll { $0 == reading }
        updated.insert(reading, at: min(index ?? updated.count, updated.count))
        readings = updated
    }

    func remove(_ reading: Reading) {
        readings.removeAll { $0 == reading }
    }
}
