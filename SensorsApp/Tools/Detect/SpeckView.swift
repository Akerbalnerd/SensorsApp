import SwiftUI

@MainActor
@Observable
final class RadiationCounter {
    private(set) var state = SpeckCounter.State()
    private(set) var problem: String?
    @ObservationIgnored private lazy var camera = ToolCamera()
    @ObservationIgnored private var isWanted = false

    func start() async {
        problem = nil
        isWanted = true
        state = SpeckCounter.State()
        #if targetEnvironment(simulator)
        // Made-up noise with a speck now and then, counted like real pictures.
        let (width, height) = (160, 120)
        var counter = SpeckCounter(width: width, height: height)
        var time = 0.0
        while !Task.isCancelled {
            for _ in 0..<(counter.state.phase == .counting ? 2 : 20) {
                time += 1 / 15
                var pixels = (0..<width * height).map { _ in UInt8.random(in: 2...8) }
                if counter.state.phase == .counting, Int.random(in: 0..<10) == 0 { pixels[.random(in: pixels.indices)] = 90 }
                counter.add(pixels, rowBytes: width, at: time)
            }
            state = counter.state
            try? await Task.sleep(for: .milliseconds(130))
        }
        #else
        do {
            _ = try await camera.start(.specks) { [weak self] sample in
                guard case .specks(let state) = sample else { return }
                Task { @MainActor in self?.show(state) }
            }
            // The page may have closed while the camera started.
            if !isWanted { camera.stop() }
        } catch {
            problem = (error as? CameraProblem)?.message ?? error.localizedDescription
        }
        #endif
    }

    func stop() {
        isWanted = false
        #if !targetEnvironment(simulator)
        camera.stop()
        #endif
    }

    private func show(_ new: SpeckCounter.State) {
        // The time is shown in seconds, so skip the pictures in between.
        guard new.phase != state.phase || new.count != state.count || Int(new.seconds) != Int(state.seconds) else { return }
        state = new
    }
}

/// Counts specks in the covered camera's picture.
struct SpeckView: View {
    @State private var counter = RadiationCounter()
    /// Goes up to start over.
    @State private var run = 0
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                BigReading(value: isStarted ? "\(state.count)" : noReading, unit: state.count == 1 ? "speck" : "specks", caption: caption)
                if case .learning(let progress) = state.phase {
                    ProgressView(value: progress).accessibilityLabel("Learning the camera's noise")
                }
                if let problem = counter.problem { ProblemLabel(problem) }
                SampleNote()
            } footer: {
                Text("Cover the back cameras completely with black tape, or lay the iPhone face up on something black in a dark room. Leave it still for a few minutes. It taps once for every speck.")
            }
            Section {
                LabeledContent("Specks a minute", value: rate)
                LabeledContent("Counting for", value: Duration.seconds(state.seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond)))
                Button("Start over") { run += 1 }
            }
            Section {
                ProblemLabel("Experimental. It can't tell you whether a place is safe.")
            } footer: {
                Text("Strong radiation can make bright specks in a camera, but this one hasn't been checked against a real source. Most specks come from the camera itself, more so when it's warm. Expect about zero almost everywhere, and don't take zero as a sign that there is no radiation. For that you need a Geiger counter.")
            }
        }
        .monospacedDigit()
        .toolStyle(title: "Radiation counter")
        .task(id: "\(run) \(scenePhase == .background)") {
            if scenePhase == .background { counter.stop() } else { await counter.start() }
        }
        .onDisappear { counter.stop() }
        .sensoryFeedback(trigger: state.count) { old, new in new > old ? .impact : nil }
    }

    private var state: SpeckCounter.State { counter.state }

    private var isStarted: Bool { state.phase == .counting || state.seconds > 0 }

    private var caption: String {
        if counter.problem != nil { return "Not available" }
        return switch state.phase {
        case .uncovered: state.seconds > 0 ? "Paused. Cover the camera again." : "Cover the back cameras"
        case .learning: "Learning the camera's own noise"
        case .counting: "Counting"
        }
    }

    private var rate: String {
        guard let rate = state.rate else { return noReading }
        return "\(format(rate.perMinute, decimals: 1)) ± \(format(rate.error, decimals: 1))"
    }
}
