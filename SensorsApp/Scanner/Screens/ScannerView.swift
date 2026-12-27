import SwiftUI

/// The 3D Scan tab: choose a sensor, start a scan, and open earlier ones.
struct ScannerView: View {
    @State private var library = ScanLibrary()
    @State private var openScan: SavedScan?
    @State private var isScanning = false
    @State private var deletionProblem: String?
    @AppStorage("scanSensor") private var sensor = ScanSensor.front
    @AppStorage("scanDetail.front") private var frontDetail = 1.0
    @AppStorage("scanDetail.back") private var backDetail = 10.0
    @AppStorage("scanDistance.front") private var frontDistance = 0.5
    @AppStorage("scanDistance.back") private var backDistance = 3.0
    @AppStorage(ScanSensor.front.scaleKey) private var frontScale = 1.0
    @AppStorage(ScanSensor.back.scaleKey) private var backScale = 1.0

    var body: some View {
        NavigationStack {
            List {
                if ScanSensor.allCases.contains(where: \.isAvailable) {
                    newScanSection
                } else {
                    ContentUnavailableView(
                        "No depth sensor", systemImage: "cube.transparent",
                        description: Text("3D scanning needs an iPhone with Face ID or LiDAR."))
                }
                if !library.scans.isEmpty { savedSection }
            }
            .navigationTitle("3D Scan")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $openScan) { scan in
                ScanResultView(scan: scan, library: library)
            }
        }
        .fullScreenCover(isPresented: $isScanning) {
            ScanCaptureView(session: ScanSession(
                sensor: sensor, settings: settings, scale: Float(sensor == .front ? frontScale : backScale), library: library
            )) { scan in
                isScanning = false
                openScan = scan
            }
        }
        .onAppear {
            if !sensor.isAvailable, let other = ScanSensor.allCases.first(where: \.isAvailable) { sensor = other }
        }
        .alert("The scan could not be deleted", isPresented: Binding(
            get: { deletionProblem != nil }, set: { if !$0 { deletionProblem = nil } }
        )) {} message: {
            Text(deletionProblem ?? "")
        }
    }

    private var settings: ScanSettings {
        sensor == .front
            ? .front(detail: Float(frontDetail / 1000), maxDistance: Float(frontDistance))
            : .back(detail: Float(backDetail / 1000), maxDistance: Float(backDistance))
    }

    private var newScanSection: some View {
        Section {
            Picker("Sensor", selection: $sensor) {
                ForEach(ScanSensor.allCases.filter(\.isAvailable)) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Detail", selection: sensor == .front ? $frontDetail : $backDetail) {
                ForEach(sensor.details, id: \.self) { detail in
                    Text("\(detail.formatted()) mm").tag(detail)
                }
            }
            VStack(alignment: .leading) {
                let distance = sensor == .front ? $frontDistance : $backDistance
                LabeledContent("Ignore beyond", value: sensor.format(distance: distance.wrappedValue))
                Slider(value: distance, in: sensor.distances, step: sensor == .front ? 0.05 : 0.5) {
                    Text("Ignore beyond")
                }
            }
            Button {
                isScanning = true
            } label: {
                Label("New scan", systemImage: "viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        } header: {
            Text("New scan")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(sensor.advice)
                #if targetEnvironment(simulator)
                Text("Simulator: the camera is replaced by a computed head.")
                #endif
            }
        }
    }

    private var savedSection: some View {
        Section("Saved scans") {
            ForEach(library.scans) { scan in
                NavigationLink {
                    ScanResultView(scan: scan, library: library)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(scan.name)
                        Text("\(scan.sensor.name) · \(scan.triangleCount.formatted()) triangles")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                do {
                    for scan in offsets.map({ library.scans[$0] }) { try library.delete(scan) }
                } catch {
                    deletionProblem = error.localizedDescription
                }
            }
        }
    }
}

extension ScanSensor {
    var name: String { self == .front ? "Front camera" : "Back LiDAR" }

    /// Voxel sizes in millimeters.
    var details: [Double] { self == .front ? [0.7, 1, 2] : [5, 10, 20] }

    var distances: ClosedRange<Double> { self == .front ? 0.25...1 : 1...5 }

    /// Where the scale correction found by measuring a known length is kept.
    var scaleKey: String { "scanScale.\(rawValue)" }

    var advice: String {
        switch self {
        case .front:
            "For faces and objects up to about half a meter. Keep the screen side 25 to 40 cm away and move slowly around the object, or turn the object against a background that is out of range."
        case .back:
            "For furniture and rooms. Stay 0.5 to 3 m away and move slowly. Small objects come out much better with the front camera."
        }
    }

    func format(distance: Double) -> String {
        self == .front ? "\(Int((distance * 100).rounded())) cm" : "\(distance.formatted(.number.precision(.fractionLength(1)))) m"
    }
}

#Preview {
    ScannerView()
}
