import SwiftUI

@MainActor
@Observable
final class PulseMeter {
    enum State: Equatable {
        case noFinger
        case settling
        case measuring
    }

    private(set) var state = State.noFinger
    private(set) var result: PulseEstimator.Result?
    private(set) var wave: [Double] = []
    private(set) var problem: String?
    @ObservationIgnored private var estimator = PulseEstimator()
    @ObservationIgnored private var coveredSince: Double?
    @ObservationIgnored private var usesGreen = false
    @ObservationIgnored private var lastEstimate = 0.0
    @ObservationIgnored private var lastRate = 0.0
    @ObservationIgnored private lazy var camera = ToolCamera()

    func start() async {
        problem = nil
        reset()
        #if targetEnvironment(simulator)
        // A made-up pulse of 68, as the camera would see it.
        state = .measuring
        var time = 0.0
        while !Task.isCancelled {
            for _ in 0..<(time == 0 ? 300 : 3) {
                time += 1 / 30
                let phase = 2 * Double.pi * 68 / 60 * time
                estimator.add(180 - sin(phase) - 0.4 * sin(2 * phase + 0.8) + Double.random(in: -0.1...0.1), at: time)
            }
            update(at: time)
            try? await Task.sleep(for: .milliseconds(100))
        }
        #else
        do {
            _ = try await camera.start(.pulse) { [weak self] sample in
                guard case .color(let time, let red, let green, let blue) = sample else { return }
                Task { @MainActor in self?.add(time: time, red: red, green: green, blue: blue) }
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
        reset()
    }

    private func reset() {
        state = .noFinger
        result = nil
        wave = []
        estimator.reset()
        (coveredSince, lastEstimate, lastRate) = (nil, 0, 0)
    }

    private func add(time: Double, red: Double, green: Double, blue: Double) {
        // Light through a finger is almost only red.
        guard red > 50, red > 1.6 * green, red > 1.6 * blue else {
            if state != .noFinger {
                camera.lockExposure(false)
                reset()
            }
            return
        }
        let since = coveredSince ?? time
        coveredSince = since
        if state == .noFinger { state = .settling }
        if state == .settling {
            // Give the camera time to adjust to the finger, and then keep it from adjusting further.
            guard time - since > 1.5 else { return }
            camera.lockExposure(true)
            usesGreen = red > 235 // Too bright to show changes.
            state = .measuring
            return
        }
        guard time - since > 2 else { return }
        estimator.add(usesGreen ? green : red, at: time)
        update(at: time)
    }

    private func update(at time: Double) {
        guard time - lastEstimate > 0.1 || lastEstimate == 0 else { return }
        lastEstimate = time
        wave = Array(estimator.wave.suffix(180))
        // The rate changes slowly, and finding it is the larger part of the work.
        guard time - lastRate > 0.5 || lastRate == 0 else { return }
        lastRate = time
        result = estimator.estimate()
    }
}

struct PulseView: View {
    @State private var meter = PulseMeter()

    var body: some View {
        List {
            Section {
                BigReading(value: format(meter.result?.beatsPerMinute, decimals: 0), unit: "bpm", caption: caption)
                HistoryPlot(values: meter.wave, range: -1.1...1.1, capacity: 180, label: "Pulse wave")
                if let problem = meter.problem { ProblemLabel(problem) }
                SampleNote()
            } footer: {
                Text("Cover the main camera and the flash with one fingertip. Press lightly, and hold still for about 10 seconds. The flash gets warm, so stop if it feels hot.\n\nThis is for fun. It isn't a medical device, so don't use it for decisions about your health.")
            }
        }
        .monospacedDigit()
        .toolStyle(title: "Heart rate")
        .whileVisible { await meter.start() } stop: { meter.stop() }
    }

    private var caption: String {
        switch meter.state {
        case .noFinger: return meter.problem == nil ? "Put a fingertip over the camera and flash" : "Not available"
        case .settling: return "Hold still"
        case .measuring:
            guard let result = meter.result else { return "Looking for your pulse. Hold still." }
            return result.quality > 0.7 ? "Steady signal" : "Weak signal. Press more lightly."
        }
    }
}
