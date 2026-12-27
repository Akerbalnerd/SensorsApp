import AVFoundation
import SwiftUI

@MainActor
@Observable
final class SoundSpectrum {
    static let barCount = 48

    /// In decibels, from low to high frequencies.
    private(set) var bars = [Double](repeating: SpectrumMath.levels.lowerBound, count: barCount)
    /// In Hz.
    private(set) var peak: Double?
    private(set) var problem: String?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var generation = 0

    func start() async {
        stop()
        generation += 1
        let generation = generation
        problem = nil
        #if targetEnvironment(simulator)
        // A made-up sound: a hum, a voice-like tone with overtones, and noise.
        while !Task.isCancelled, generation == self.generation {
            let time = Date.now.timeIntervalSinceReferenceDate
            let decibels = (0..<2048).map { Self.sampleLevel(Double($0) * 48_000 / 4096, at: time) }
            show(decibels, binWidth: 48_000 / 4096, generation)
            try? await Task.sleep(for: .milliseconds(80))
        }
        #else
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = "Microphone access is off for this app in Settings."
            return
        }
        guard !Task.isCancelled, generation == self.generation else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: .mixWithOthers)
            try session.setActive(true)
            let engine = AVAudioEngine()
            guard engine.inputNode.outputFormat(forBus: 0).sampleRate > 0, let analyzer = SpectrumAnalyzer() else {
                throw CocoaError(.featureUnsupported)
            }
            Self.listen(engine, analyzer) { [weak self] decibels, binWidth in
                Task { @MainActor in self?.show(decibels, binWidth: binWidth, generation) }
            }
            try engine.start()
            self.engine = engine
        } catch {
            problem = "The microphone could not be started."
        }
        #endif
    }

    #if targetEnvironment(simulator)
    private static func sampleLevel(_ frequency: Double, at time: Double) -> Float {
        let tones: [(frequency: Double, level: Double)] = [(120, -50), (440, -28), (880, -38), (1320, -47), (3500, -58)]
        var level = -78 - frequency / 1500 + Double.random(in: -4...4)
        for tone in tones {
            let distance = (frequency - tone.frequency) / 14
            level = max(level, tone.level + 3 * sin(time * 3 + tone.frequency) - distance * distance)
        }
        return Float(level)
    }
    #endif

    func stop() {
        generation += 1
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Outside the main actor, because the sound arrives on an audio thread.
    private nonisolated static func listen(
        _ engine: AVAudioEngine, _ analyzer: SpectrumAnalyzer, onSpectrum: @escaping @Sendable ([Float], Double) -> Void
    ) {
        let format = engine.inputNode.outputFormat(forBus: 0)
        let binWidth = format.sampleRate / Double(SpectrumAnalyzer.size)
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            if let decibels = analyzer.add(buffer) { onSpectrum(decibels, binWidth) }
        }
    }

    private func show(_ decibels: [Float], binWidth: Double, _ generation: Int) {
        guard generation == self.generation else { return }
        let new = SpectrumMath.bars(decibels, binWidth: binWidth, count: Self.barCount)
        // Rise at once and fall slowly, which is easier to follow.
        bars = zip(bars, new).map { max($1, $0 - 4) }
        peak = SpectrumMath.peak(decibels, binWidth: binWidth)
    }
}

struct SpectrumView: View {
    @Environment(Sensors.self) private var sensors
    @State private var spectrum = SoundSpectrum()

    var body: some View {
        List {
            Section {
                BigReading(
                    value: format(spectrum.peak, decimals: 0), unit: "Hz",
                    caption: spectrum.peak.map { "Strongest tone, near the note \(SpectrumMath.note($0))" } ?? "No clear tone")
                SpectrumBars(bars: spectrum.bars).frame(height: 240)
                if let problem = spectrum.problem { ProblemLabel(problem) }
                SampleNote()
            } footer: {
                Text("Low sounds are on the left and high sounds on the right. The sound itself is never saved.")
            }
        }
        .monospacedDigit()
        .toolStyle(title: "Sound spectrum")
        .whileVisible {
            // Both use the microphone.
            sensors.device.stopMicrophone()
            await spectrum.start()
        } stop: {
            spectrum.stop()
        }
    }
}

private struct SpectrumBars: View {
    let bars: [Double]

    var body: some View {
        Canvas { context, size in
            let plot = CGSize(width: size.width, height: size.height - 18)
            for frequency in [100.0, 1000, 10_000] {
                let x = plot.width * SpectrumMath.position(of: frequency)
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: plot.height))
                context.stroke(line, with: .color(.secondary.opacity(0.3)), lineWidth: 1)
                let label = frequency < 1000 ? "\(Int(frequency)) Hz" : "\(Int(frequency / 1000)) kHz"
                context.draw(Text(label).font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: x, y: size.height - 7))
            }
            let levels = SpectrumMath.levels
            let width = plot.width / Double(bars.count)
            for (index, level) in bars.enumerated() {
                let share = (level - levels.lowerBound) / (levels.upperBound - levels.lowerBound)
                let height = max(2, plot.height * min(1, max(0, share)))
                let bar = CGRect(x: Double(index) * width + 1, y: plot.height - height, width: width - 2, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .style(.tint))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Sound spectrum")
    }
}
