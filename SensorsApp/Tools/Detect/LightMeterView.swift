import SwiftUI

@MainActor
@Observable
final class LightMeter {
    private(set) var exposureValue: Double?
    private(set) var problem: String?
    @ObservationIgnored private(set) lazy var camera = ToolCamera()

    func start() async {
        problem = nil
        #if targetEnvironment(simulator)
        exposureValue = 7.4
        #else
        do {
            _ = try await camera.start(.light) { [weak self] sample in
                guard case .exposure(let aperture, let duration, let iso, let offset) = sample,
                      let value = LightMath.exposureValue(aperture: aperture, duration: duration, iso: iso, offset: offset)
                else { return }
                Task { @MainActor in self?.show(value) }
            }
            if Task.isCancelled { camera.stop() }
        } catch {
            problem = (error as? CameraProblem)?.message ?? error.localizedDescription
        }
        #endif
    }

    func stop() {
        #if !targetEnvironment(simulator)
        camera.stop()
        #endif
    }

    private func show(_ value: Double) {
        // Small changes are the camera making up its mind.
        exposureValue = exposureValue.map { abs(value - $0) > 1 ? value : $0 + (value - $0) * 0.3 } ?? value
    }
}

struct LightMeterView: View {
    @State private var meter = LightMeter()
    /// In stops. Phones differ, so this lets the reading match a real meter.
    @AppStorage("lightCorrection") private var correction = 0.0

    var body: some View {
        let value = meter.exposureValue.map { $0 + correction }
        let lux = value.map(LightMath.lux)
        List {
            Section {
                BigReading(value: lux.map(Self.rounded) ?? noReading, unit: "lux", caption: lux.map(LightMath.description) ?? "Starting the camera")
                #if !targetEnvironment(simulator)
                CameraPreview(layer: meter.camera.previewLayer)
                    .frame(height: 220)
                    .clipShape(.rect(cornerRadius: 14))
                #endif
                if let problem = meter.problem { ProblemLabel(problem) }
                SampleNote()
            } footer: {
                Text("Point the back camera at a plain, light gray surface where you want to know the brightness. White paper reads too high and dark things too low.")
            }
            Section {
                LabeledContent("Exposure value at ISO 100", value: format(value, decimals: 1))
                Stepper(value: $correction, in: -3...3, step: 0.1) {
                    LabeledContent("Correction", value: (correction >= 0 ? "+" : "") + format(correction, decimals: 1))
                }
            } footer: {
                Text("This is an estimate. If you have a real light meter, change the correction until the two agree.")
            }
        }
        .monospacedDigit()
        .toolStyle(title: "Light meter")
        .whileVisible { await meter.start() } stop: { meter.stop() }
    }

    /// Two digits are as much as this can tell.
    private static func rounded(_ lux: Double) -> String {
        lux.formatted(.number.precision(.significantDigits(1...2)))
    }
}
