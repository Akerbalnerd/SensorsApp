import SwiftUI

/// Shows a saved scan, measures it, and shares it.
struct ScanResultView: View {
    @State var scan: SavedScan
    let library: ScanLibrary
    @State private var mesh: ScanMesh?
    @State private var problem: String?
    @State private var showsColor = true
    @State private var isMeasuring = false
    @State private var points: [SIMD3<Float>] = []
    @State private var asksForLength = false
    @State private var trueLength = ""
    @State private var isRescaling = false
    @State private var scaleProblem: String?

    var body: some View {
        Group {
            if let mesh, !isRescaling {
                FinishedScanView(mesh: mesh, showsColor: showsColor, points: $points, isMeasuring: isMeasuring)
                    .ignoresSafeArea(edges: .horizontal)
                    .id(scan)
                    .accessibilityIdentifier("scan-model")
                    .overlay(alignment: .top) { sizeLabel(mesh) }
            } else if let problem {
                ContentUnavailableView("Can't open this scan", systemImage: "exclamationmark.triangle", description: Text(problem))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) { if mesh != nil { controls } }
        .navigationTitle(scan.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("Share", systemImage: "square.and.arrow.up") {
                ShareLink("PLY with colors", item: scan.url)
                ShareLink("STL for 3D printing", item: STLExport(scan: scan), preview: SharePreview(scan.name))
            }
        }
        .task {
            let scan = scan
            do {
                mesh = try await Task.detached { try scan.mesh() }.value
            } catch {
                problem = error.localizedDescription
            }
        }
        .alert("True length in millimeters", isPresented: $asksForLength) {
            TextField("Millimeters", text: $trueLength).keyboardType(.decimalPad)
            Button("Correct") { Task { await correctScale() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Resizes this scan to match. New \(scan.sensor == .front ? "front camera" : "LiDAR") scans get the same correction.")
        }
        .alert("The size was not changed", isPresented: Binding(
            get: { scaleProblem != nil }, set: { if !$0 { scaleProblem = nil } }
        )) {} message: {
            Text(scaleProblem ?? "")
        }
    }

    private func sizeLabel(_ mesh: ScanMesh) -> some View {
        let size = mesh.bounds.map { ($0.max - $0.min) * 1000 } ?? .zero
        return Text("\(Int(size.x)) × \(Int(size.y)) × \(Int(size.z)) mm · \(mesh.triangleCount.formatted()) triangles")
            .font(.footnote)
            .monospacedDigit()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: .capsule)
            .padding(.top, 8)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if isMeasuring {
                HStack {
                    if let length {
                        Text("\(length.formatted(.number.precision(.fractionLength(1)))) mm")
                            .font(.title2.weight(.semibold))
                            .monospacedDigit()
                        Spacer()
                        Button("Correct size") { trueLength = ""; asksForLength = true }
                            .buttonStyle(.bordered)
                    } else {
                        Text(points.isEmpty ? "Tap two points on the scan." : "Tap the second point.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Toggle("Measure", systemImage: "ruler", isOn: $isMeasuring)
                Toggle("Color", systemImage: "paintpalette", isOn: $showsColor)
            }
            .toggleStyle(.button)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.bar)
        .onChange(of: isMeasuring) { points = [] }
    }

    /// The distance between the two tapped points in millimeters.
    private var length: Double? {
        points.count == 2 ? Double((points[1] - points[0]).length * 1000) : nil
    }

    private func correctScale() async {
        // The keyboard follows the phone's region, which may use a decimal comma.
        guard let length, let mesh, let entered = try? Double(trueLength, format: .number) else { return }
        let factor = entered / length
        // More than this is a mistyped number, not a sensor error.
        guard factor > 0.8, factor < 1.25 else {
            scaleProblem = "That is \(Int(abs(factor - 1) * 100))% away from the measured length. Check the number and the two points."
            return
        }
        isRescaling = true
        defer { isRescaling = false }
        do {
            guard let updated = try await library.rescale(scan, mesh: mesh, by: Float(factor)) else { return }
            UserDefaults.standard.set(Double(updated.scale), forKey: scan.sensor.scaleKey)
            var resized = mesh
            resized.scale(by: Float(factor))
            self.mesh = resized
            points = points.map { $0 * Float(factor) }
            scan = updated
        } catch {
            scaleProblem = error.localizedDescription
        }
    }
}
