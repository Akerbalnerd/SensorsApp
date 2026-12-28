import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case recording, drive, flight, liveActivity
    case rangefinder, distanceFinder, scan
    case metalDetector, spectrum, light, pulse, bluetooth, infrared, radiation

    var id: Self { self }

    var title: String {
        switch self {
        case .recording: "Recording"
        case .drive: "Drive"
        case .flight: "Flight"
        case .liveActivity: "Live Activity"
        case .rangefinder: "Rangefinder"
        case .distanceFinder: "Distance to iPhone"
        case .scan: "3D Scan"
        case .metalDetector: "Metal detector"
        case .spectrum: "Sound spectrum"
        case .light: "Light meter"
        case .pulse: "Heart rate"
        case .bluetooth: "Bluetooth scanner"
        case .infrared: "Infrared spotter"
        case .radiation: "Radiation counter"
        }
    }

    var summary: String {
        switch self {
        case .recording: "Save readings as a graph and spreadsheet"
        case .drive: "Acceleration times, top speed and g-force"
        case .flight: "Altitude, cabin pressure, bumps and time left"
        case .liveActivity: "Readings on the lock screen and Dynamic Island"
        case .rangefinder: "How far away something is"
        case .distanceFinder: "To another iPhone running this app"
        case .scan: "3D models of objects and rooms"
        case .metalDetector: "Finds iron and magnets"
        case .spectrum: "Which frequencies are in a sound"
        case .light: "How bright it is, using the camera"
        case .pulse: "With a fingertip on the camera"
        case .bluetooth: "Devices nearby and their signal"
        case .infrared: "See the light of a TV remote"
        case .radiation: "Experimental, with the camera covered"
        }
    }

    var symbol: String {
        switch self {
        case .recording: "record.circle"
        case .drive: "car"
        case .flight: "airplane"
        case .liveActivity: "lock.iphone"
        case .rangefinder: "scope"
        case .distanceFinder: "iphone.radiowaves.left.and.right"
        case .scan: "cube.transparent"
        case .metalDetector: "dot.radiowaves.left.and.right"
        case .spectrum: "waveform"
        case .light: "sun.max"
        case .pulse: "heart"
        case .bluetooth: "antenna.radiowaves.left.and.right"
        case .infrared: "av.remote"
        case .radiation: "atom"
        }
    }

    static let sections: [(title: String, tools: [Tool])] = [
        ("Record and travel", [.recording, .drive, .flight, .liveActivity]),
        ("Measure", [.rangefinder, .distanceFinder, .scan]),
        ("Detect", [.metalDetector, .spectrum, .light, .pulse, .bluetooth, .infrared, .radiation]),
    ]
}

/// The Tools tab.
struct ToolsPage: View {
    @Environment(Recorder.self) private var recorder
    @Environment(LiveReadings.self) private var live

    var body: some View {
        NavigationStack {
            List {
                ForEach(Tool.sections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.tools) { row($0) }
                    }
                }
            }
            .toolStyle(title: "Tools")
            .navigationDestination(for: Tool.self) { tool in
                switch tool {
                case .recording: RecordingView()
                case .drive: DriveView()
                case .flight: FlightView()
                case .liveActivity: LiveReadingsView()
                case .rangefinder: RangefinderView()
                case .distanceFinder: DistanceFinderView()
                case .scan: ScannerView()
                case .metalDetector: MetalDetectorView()
                case .spectrum: SpectrumView()
                case .light: LightMeterView()
                case .pulse: PulseView()
                case .bluetooth: BluetoothView()
                case .infrared: InfraredView()
                case .radiation: SpeckView()
                }
            }
        }
    }

    private func status(of tool: Tool) -> String? {
        if tool == .recording, recorder.isRecording { return "Recording now" }
        if tool == .liveActivity, live.isOn { return "On" }
        return nil
    }

    private func row(_ tool: Tool) -> some View {
        NavigationLink(value: tool) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.title)
                    Text(status(of: tool) ?? tool.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: tool.symbol)
            }
        }
        .accessibilityIdentifier("tool-\(tool.rawValue)")
    }
}
