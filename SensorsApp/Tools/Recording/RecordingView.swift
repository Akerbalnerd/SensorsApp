import Charts
import SwiftUI

/// Chooses what to record, records it, and lists earlier recordings.
struct RecordingView: View {
    @Environment(Recorder.self) private var recorder
    @Environment(Sensors.self) private var sensors
    @State private var library = RecordingLibrary()
    @State private var deletionProblem: String?

    var body: some View {
        @Bindable var recorder = recorder
        List {
            Section {
                if let start = recorder.startedAt {
                    BigReading(
                        value: Duration.seconds(max(0, sensors.second.timeIntervalSince(start))).formatted(.time(pattern: .minuteSecond)),
                        caption: "\(recorder.lineCount.formatted()) lines saved")
                }
                Button {
                    if recorder.isRecording {
                        recorder.stop()
                        library.reload()
                    } else {
                        recorder.start(with: sensors)
                    }
                } label: {
                    Label(recorder.isRecording ? "Stop" : "Record", systemImage: recorder.isRecording ? "stop.fill" : "record.circle")
                        // A list otherwise gives the symbol the accent color.
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(recorder.readings.isEmpty)
                if let problem = recorder.problem { ProblemLabel(problem) }
            } footer: {
                Text("Recording goes on while you use the rest of the app. It pauses while the app is in the background or the iPhone is locked, unless a Live Activity is on.")
            }

            Section("What to record") {
                NavigationLink {
                    RecordedReadingsView()
                } label: {
                    LabeledContent("Readings", value: "\(recorder.readings.count)")
                }
                Picker("How often", selection: $recorder.pace) {
                    ForEach(Recorder.Pace.allCases) { Text($0.title).tag($0) }
                }
            }
            .disabled(recorder.isRecording)

            if !saved.isEmpty {
                Section("Saved recordings") {
                    ForEach(saved) { recording in
                        NavigationLink {
                            RecordingDetailView(recording: recording)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(recording.name)
                                Text(Int64(recording.size).formatted(.byteCount(style: .file)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("saved-recording")
                    }
                    .onDelete(perform: delete)
                }
            }
        }
        .toolStyle(title: "Recording")
        .onAppear { library.reload() }
        .alert("The recording could not be deleted", isPresented: Binding(
            get: { deletionProblem != nil }, set: { if !$0 { deletionProblem = nil } }
        )) {} message: {
            Text(deletionProblem ?? "")
        }
    }

    /// Leaves out the file that is being written.
    private var saved: [SavedRecording] {
        guard let start = recorder.startedAt else { return library.recordings }
        return library.recordings.filter { $0.date < start.addingTimeInterval(-1) }
    }

    private func delete(_ offsets: IndexSet) {
        do {
            for recording in offsets.map({ saved[$0] }) { try library.delete(recording) }
        } catch {
            deletionProblem = error.localizedDescription
        }
    }
}

private struct RecordedReadingsView: View {
    @Environment(Recorder.self) private var recorder

    var body: some View {
        List {
            ForEach(ReadingGroup.allCases) { group in
                Section(group.title) {
                    ForEach(group.readings) { reading in
                        Toggle(reading.title, isOn: Binding(
                            get: { recorder.readings.contains(reading) }, set: { _ in recorder.toggle(reading) }))
                    }
                }
            }
        }
        .toolStyle(title: "Readings")
    }
}

/// A recording as graphs, one for each column of numbers, because their units differ.
struct RecordingDetailView: View {
    let recording: SavedRecording
    @State private var graphs: [Graph]?
    @State private var problem: String?
    @State private var selectedTime: Double?

    struct Point: Identifiable, Sendable {
        var id: Int
        var time: Double
        var value: Double
    }

    struct Graph: Identifiable, Sendable {
        var id: Int
        var name: String
        var points: [Point]

        func value(at time: Double) -> Double? {
            points.min { abs($0.time - time) < abs($1.time - time) }?.value
        }
    }

    var body: some View {
        List {
            if let problem {
                ProblemLabel(problem)
            } else if let graphs {
                if graphs.isEmpty {
                    ContentUnavailableView("No numbers", systemImage: "chart.xyaxis.line",
                                           description: Text("The sensors had no readings during this recording."))
                }
                ForEach(graphs) { graph in
                    Section { GraphView(graph: graph, selectedTime: $selectedTime) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .toolStyle(title: recording.name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: recording.url)
            }
        }
        .task {
            let url = recording.url
            do {
                graphs = try await Task.detached {
                    let file = RecordingFile(try String(contentsOf: url, encoding: .utf8))
                    return file.columns.filter(\.hasNumbers).map { column in
                        Graph(id: column.id, name: column.name, points: file.points(of: column).enumerated().map {
                            Point(id: $0.offset, time: $0.element.time, value: $0.element.value)
                        })
                    }
                }.value
            } catch {
                problem = "The recording could not be opened. \(error.localizedDescription)"
            }
        }
    }
}

private struct GraphView: View {
    let graph: RecordingDetailView.Graph
    @Binding var selectedTime: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(graph.name).font(.headline)
                Text(caption).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Chart {
                ForEach(graph.points) { point in
                    LineMark(x: .value("Seconds", point.time), y: .value(graph.name, point.value))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                        .foregroundStyle(.tint)
                }
                if let selectedTime {
                    RuleMark(x: .value("Seconds", selectedTime)).foregroundStyle(.secondary)
                }
            }
            .chartXScale(domain: 0...max(1, graph.points.last?.time ?? 1))
            .chartYScale(domain: valueRange)
            .chartXAxisLabel("Seconds")
            .chartXSelection(value: $selectedTime)
            .frame(height: 170)
        }
        .padding(.vertical, 4)
    }

    /// A little more than the values, so that a reading that never changed has a scale too.
    private var valueRange: ClosedRange<Double> {
        let values = graph.points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let margin = high > low ? (high - low) * 0.05 : max(1, abs(high) * 0.1)
        return (low - margin)...(high + margin)
    }

    private var caption: String {
        if let selectedTime, let value = graph.value(at: selectedTime) {
            return "\(Self.text(value)) at \(format(selectedTime, decimals: 1, unit: "s"))"
        }
        let values = graph.points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return "" }
        return "Lowest \(Self.text(low)), highest \(Self.text(high))"
    }

    private static func text(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...5))) }
}
