import Foundation
import Testing
@testable import SensorsApp

struct SpectrumAnalyzerTests {
    @Test func measuresAToneAtTheRightFrequencyAndLevel() throws {
        // Half of full strength is 6 dB down.
        let samples = (0..<SpectrumAnalyzer.size).map { 0.5 * sin(2 * Float.pi * 1000 * Float($0) / 48_000) }
        let decibels = try #require(SpectrumAnalyzer()).decibels(samples)
        let binWidth = 48_000.0 / Double(SpectrumAnalyzer.size)
        let peak = try #require(SpectrumMath.peak(decibels, binWidth: binWidth))
        #expect(abs(peak - 1000) < 3)
        #expect(abs(try #require(decibels.max()) + 6) < 1.5)
    }
}

@MainActor
struct RecorderTests {
    @Test func recordsChosenReadings() throws {
        let folder = URL.temporaryDirectory.appending(path: "RecorderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "RecorderTests-\(UUID().uuidString)"))
        defaults.set(["pressure", "userAcceleration", "activity"], forKey: "recordedReadings")
        let recorder = Recorder(defaults: defaults, folder: folder)
        let sensors = Sensors()
        sensors.motion.start()
        recorder.start(with: sensors)
        recorder.refresh(from: sensors)
        recorder.toggle(.pressure) // Has no effect while recording.
        recorder.stop()

        let url = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let file = RecordingFile(try String(contentsOf: url, encoding: .utf8))
        #expect(file.columns.map(\.name) == [
            "Air pressure (hPa)", "Acceleration without gravity X (g)", "Acceleration without gravity Y (g)",
            "Acceleration without gravity Z (g)", "Activity",
        ])
        #expect(file.times.count == 1)
        #expect(file.columns[0].values == [1013.2])
        #expect(!file.columns[4].hasNumbers)
    }
}

@MainActor
struct TerminalTests {
    @Test func namesFitTheirColumn() {
        let names = Reading.allCases.map(\.terminalName)
        #expect(Set(names).count == names.count)
        #expect(names.allSatisfy { $0.count < Reading.terminalNameWidth })
    }

    @Test func linesKeepTheirWidth() {
        let small = ReadingValue(Vector(x: 0.001, y: -0.02, z: 1), unit: "g").terminalText
        #expect(small == "x  0.001 y -0.020 z  1.000 g")
        #expect(ReadingValue(Vector(x: -10, y: 9.5, z: 0), unit: "g").terminalText.count == small.count)
        #expect(ReadingValue(12.34, decimals: 1, unit: "m").terminalText == "12.3 m")
    }

    @Test func everySensorRuns() {
        #expect(SensorNeeds.single.allSatisfy(DisplayMode.terminal.needs.contains))
    }
}

struct SensorNeedsTests {
    @Test func onlyWhatIsShownRuns() {
        #expect(SensorNeeds([.pressure, .steps]).isEmpty)
        #expect(SensorNeeds([.speed, .gyroscope]) == [.location, .rawMotion])
        #expect(SensorNeeds([.trueHeading]).contains(.location))
    }
}
