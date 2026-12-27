import SwiftUI

/// Compares the magnetic field with what it was at the start. Iron and magnets change it.
@MainActor
@Observable
final class MetalDetector {
    static let historyLength = 150
    static let fullScale = 100.0

    /// In µT, all directions together.
    private(set) var strength: Double?
    private(set) var history: [Double] = []
    /// Goes up faster the more metal there is, which makes the phone tick.
    private(set) var ticks = 0
    private var zero: Double?
    private var zeroSamples: [Double] = []
    private var usesCalibratedField = false
    private var tickProgress = 0.0

    var change: Double? {
        guard let strength, let zero else { return nil }
        return abs(strength - zero)
    }

    var verdict: String {
        guard let change else { return "Hold still for a second" }
        return switch change {
        case ..<4: "Nothing nearby"
        case ..<15: "Something faint"
        case ..<50: "Metal nearby"
        default: "Very close, or a magnet"
        }
    }

    func setZero() {
        zero = nil
        zeroSamples = []
        history = []
    }

    func refresh(from sensors: Sensors) {
        let calibrated = sensors.motion.fused?.magneticField
        guard let field = calibrated ?? sensors.motion.raw.magneticField else { strength = nil; return }
        // The two differ by the phone's own magnetism, so they can't share a zero.
        if usesCalibratedField != (calibrated != nil) { setZero() }
        usesCalibratedField = calibrated != nil

        let strength = (field.x * field.x + field.y * field.y + field.z * field.z).squareRoot()
        self.strength = strength
        if zero == nil {
            zeroSamples.append(strength)
            if zeroSamples.count >= 8 { zero = zeroSamples.reduce(0, +) / Double(zeroSamples.count) }
        }
        guard let change else { return }
        history.append(change)
        history.removeFirst(max(0, history.count - Self.historyLength))
        // Up to eight ticks a second.
        tickProgress += change < 4 ? 0 : min(0.8, change / Self.fullScale)
        if tickProgress >= 1 {
            tickProgress = 0
            ticks += 1
        }
    }
}

struct MetalDetectorView: View {
    @Environment(Sensors.self) private var sensors
    @State private var detector = MetalDetector()

    var body: some View {
        List {
            Section {
                BigReading(value: format(detector.change, decimals: 0), unit: "µT", caption: detector.verdict)
                Gauge(value: min(MetalDetector.fullScale, detector.change ?? 0), in: 0...MetalDetector.fullScale) {
                    Text("Change in magnetic field")
                }
                .gaugeStyle(.accessoryLinearCapacity)
                .accessibilityHidden(true)
                HistoryPlot(
                    values: detector.history, range: 0...max(20, detector.history.max() ?? 0),
                    capacity: MetalDetector.historyLength, label: "Change over the last 15 seconds")
                SampleNote()
            }
            Section {
                LabeledContent("Magnetic field now", value: format(detector.strength, decimals: 1, unit: "µT"))
                Button("Set to zero here") { detector.setZero() }
            } footer: {
                Text("Hold the top of the iPhone away from metal and set it to zero, then sweep slowly. It ticks faster as you get closer. It finds iron, steel and magnets within a few centimeters. Aluminum, copper and gold don't show. Remove magnetic cases first.")
            }
        }
        .monospacedDigit()
        .toolStyle(title: "Metal detector")
        .needsSensors([.fusedMotion, .rawMotion])
        .onChange(of: sensors.now) { detector.refresh(from: sensors) }
        .sensoryFeedback(.impact, trigger: detector.ticks)
    }
}
