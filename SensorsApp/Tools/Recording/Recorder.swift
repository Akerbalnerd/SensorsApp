import Foundation
import Observation

/// Writes chosen readings to a spreadsheet file while they come in, so nothing is lost if the app closes.
@MainActor
@Observable
final class Recorder {
    enum Pace: String, CaseIterable, Identifiable {
        case fast, slow

        var id: Self { self }
        var title: String { self == .fast ? "10 times a second" : "Once a second" }
        /// The readings are refreshed every tenth of a second, give or take a little.
        fileprivate var interval: TimeInterval { self == .fast ? 0 : 0.95 }
    }

    private(set) var readings: [Reading] {
        didSet { defaults.set(readings.map(\.rawValue), forKey: "recordedReadings") }
    }
    var pace: Pace {
        didSet { defaults.set(pace.rawValue, forKey: "recordingPace") }
    }
    private(set) var startedAt: Date?
    private(set) var lineCount = 0
    private(set) var problem: String?

    var isRecording: Bool { startedAt != nil }

    @ObservationIgnored private var file: FileHandle?
    /// Keeps the recorded sensors running, whichever page is open.
    @ObservationIgnored private let request = UUID()
    @ObservationIgnored private weak var sensors: Sensors?
    @ObservationIgnored private var lastLine = Date.distantPast
    /// A change of unit halfway would mix two units in one column.
    @ObservationIgnored private var speedUnit = SpeedUnit.kilometersPerHour
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let clock = Recorder.formatter("yyyy-MM-dd HH:mm:ss.S")

    init(defaults: UserDefaults = .standard, folder: URL = RecordingLibrary.folder) {
        self.defaults = defaults
        self.folder = folder
        readings = defaults.stringArray(forKey: "recordedReadings")?.compactMap(Reading.init)
            ?? [.speed, .altitude, .userAcceleration, .pressure]
        pace = defaults.string(forKey: "recordingPace").flatMap(Pace.init) ?? .fast
    }

    func toggle(_ reading: Reading) {
        guard !isRecording else { return }
        if readings.contains(reading) {
            readings.removeAll { $0 == reading }
        } else {
            // Columns follow the order of the pages.
            readings = Reading.allCases.filter { readings.contains($0) || $0 == reading }
        }
    }

    func start(with sensors: Sensors) {
        guard !isRecording, !readings.isEmpty else { return }
        problem = nil
        speedUnit = sensors.speedUnit
        let names = readings.flatMap { reading -> [String] in
            let value = reading.value(from: sensors)
            let unit = value.unit.isEmpty ? "" : " (\(value.unit))"
            return value.parts.map { $0.label.isEmpty ? reading.title + unit : "\(reading.title) \($0.label)\(unit)" }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: "Recording \(Self.formatter("yyyy-MM-dd HH.mm.ss").string(from: .now)).csv")
            try Data(RecordingFile.header(names).utf8).write(to: url)
            let file = try FileHandle(forWritingTo: url)
            try file.seekToEnd()
            self.file = file
            lineCount = 0
            lastLine = .distantPast
            startedAt = .now
            self.sensors = sensors
            sensors.request(SensorNeeds(readings).union(pace == .fast ? .device : []), for: request)
        } catch {
            problem = "The recording could not be started. \(error.localizedDescription)"
        }
    }

    func stop() {
        try? file?.close()
        file = nil
        startedAt = nil
        sensors?.request([], for: request)
        sensors = nil
    }

    /// Adds a line if it is time for one. Called on every refresh of the readings.
    func refresh(from sensors: Sensors) {
        guard let startedAt, let file, sensors.now.timeIntervalSince(lastLine) >= pace.interval else { return }
        lastLine = sensors.now
        let line = RecordingFile.line(
            date: clock.string(from: sensors.now),
            seconds: max(0, sensors.now.timeIntervalSince(startedAt)),
            values: readings.flatMap { fields(for: $0, from: sensors) })
        do {
            try file.write(contentsOf: Data(line.utf8))
            lineCount += 1
        } catch {
            stop()
            problem = "The recording stopped. \(error.localizedDescription)"
        }
    }

    private func fields(for reading: Reading, from sensors: Sensors) -> [String] {
        if reading == .speed {
            return [sensors.speed.map(speedUnit.convert).map(Self.number) ?? ""]
        }
        return reading.value(from: sensors).parts.map { part in
            part.number.map(Self.number) ?? (part.text == noReading ? "" : part.text)
        }
    }

    private static func number(_ value: Double) -> String { String(format: "%.9g", value) }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }
}

struct SavedRecording: Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    let size: Int

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

@MainActor
@Observable
final class RecordingLibrary {
    nonisolated static let folder = URL.documentsDirectory.appending(path: "Recordings", directoryHint: .isDirectory)

    private(set) var recordings: [SavedRecording] = []

    func reload() {
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: Array(keys))) ?? []
        recordings = files.filter { $0.pathExtension == "csv" }.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            return SavedRecording(url: url, date: values?.creationDate ?? .distantPast, size: values?.fileSize ?? 0)
        }
        .sorted { $0.date > $1.date }
    }

    func delete(_ recording: SavedRecording) throws {
        try FileManager.default.removeItem(at: recording.url)
        reload()
    }
}
