import SwiftUI

struct RangefinderView: View {
    @Environment(Sensors.self) private var sensors
    @Environment(\.scenePhase) private var scenePhase
    @State private var finder = Rangefinder()
    @AppStorage("rangeMethod") private var method = RangeMethod.lidar
    @AppStorage("rangeTargetHeight") private var targetHeight = 1.7
    @AppStorage("rangePhoneHeight") private var phoneHeight = 1.5
    @State private var zoom = 1.0
    /// The lines' places in the picture, from 0 at the top to 1 at the bottom.
    @State private var top = 0.35
    @State private var bottom = 0.65
    /// How much of the camera's long side is between the lines.
    @State private var share = 0.0
    @State private var isCalibrating = false

    var body: some View {
        List {
            Section {
                Picker("Method", selection: $method) {
                    ForEach(RangeMethod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                BigReading(value: estimate?.text ?? noReading, caption: caption)
                picture
                    .frame(height: 260)
                    .clipShape(.rect(cornerRadius: 14))
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                if let problem = finder.problem { ProblemLabel(problem) }
                SampleNote()
            }
            settings
        }
        .monospacedDigit()
        .toolStyle(title: "Rangefinder")
        .needsSensors(method == .tilt ? .fusedMotion : [])
        // Restarts when the method changes, and stops in the background.
        .task(id: "\(method.rawValue) \(scenePhase == .background)") {
            if scenePhase == .background { finder.stop() } else { await finder.start(method) }
            finder.setZoom(zoom)
        }
        .onDisappear { finder.stop() }
        .onChange(of: zoom) { finder.setZoom(zoom) }
        .sheet(isPresented: $isCalibrating) { CalibrationView(finder: finder) }
    }

    private var estimate: RangeEstimate? {
        switch method {
        case .lidar, .stereo:
            return finder.measured
        case .size:
            return RangeMath.size(height: targetHeight, share: share, fieldOfView: finder.fieldOfView, zoom: zoom)
        case .tilt:
            guard let gravity = sensors.motion.fused?.gravity else { return nil }
            let down = RangeMath.angleBelowHorizon(gravityX: gravity.x, y: gravity.y, z: gravity.z)
            return RangeMath.tilt(phoneHeight: phoneHeight, down: down)
        }
    }

    private var caption: String {
        if let estimate { return finder.note ?? estimate.rangeText }
        if let note = finder.note { return note }
        switch method {
        case .lidar, .stereo: return finder.problem == nil ? "Aim at something" : "Not available"
        case .size: return "Put the lines at the top and bottom"
        case .tilt: return "Aim below the horizon"
        }
    }

    // MARK: Picture

    private var picture: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let layer = finder.previewLayer {
                    CameraPreview(layer: layer)
                        // The two lenses compare a small area, so show it larger.
                        .scaleEffect(method == .stereo ? 3 : 1)
                }
                if method == .size {
                    line(at: $top, in: proxy.size)
                    line(at: $bottom, in: proxy.size)
                } else {
                    Crosshair()
                }
            }
            .coordinateSpace(.named("picture"))
            .onChange(of: [top, bottom, proxy.size.height, finder.fieldOfView], initial: true) { updateShare(proxy.size) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera picture")
    }

    private func line(at place: Binding<Double>, in size: CGSize) -> some View {
        ZStack {
            Rectangle().fill(.yellow).frame(height: 2)
            Capsule().fill(.yellow).frame(width: 44, height: 14).overlay {
                Image(systemName: "line.3.horizontal").font(.caption2).foregroundStyle(.black)
            }
        }
        .frame(width: size.width, height: 44)
        .contentShape(.rect)
        .position(x: size.width / 2, y: size.height * place.wrappedValue)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("picture")).onChanged { drag in
            place.wrappedValue = min(0.98, max(0.02, drag.location.y / size.height))
        })
        .accessibilityElement()
        .accessibilityLabel("Measuring line")
        .accessibilityAdjustableAction { direction in
            place.wrappedValue = min(0.98, max(0.02, place.wrappedValue + (direction == .increment ? -0.01 : 0.01)))
        }
    }

    private func updateShare(_ size: CGSize) {
        guard let layer = finder.previewLayer else {
            // Only the simulator has no picture here. Its made-up camera shows the full height.
            share = abs(bottom - top)
            return
        }
        // The picture is cropped to fit, so ask what the camera sees at each line. Its long side runs down the screen.
        let points = [top, bottom].map {
            layer.captureDevicePointConverted(fromLayerPoint: CGPoint(x: size.width / 2, y: size.height * $0))
        }
        share = hypot(points[0].x - points[1].x, 0)
    }

    // MARK: Settings

    @ViewBuilder private var settings: some View {
        Section {
            switch method {
            case .lidar:
                EmptyView()
            case .stereo:
                if let pair = finder.lensPair { LabeledContent("Lenses", value: pair.name) }
                LabeledContent("Distance between lenses", value: format(finder.lensSpacing, decimals: 1, unit: "mm"))
                Button(finder.isCalibrated ? "Match the lenses again" : "Match the lenses") { isCalibrating = true }
            case .size:
                HeightRow(title: "Height of the target", height: $targetHeight, range: 0.05...300)
                HStack {
                    ForEach([("Person", 1.7), ("Door", 2.0), ("Car", 1.5), ("Bus", 3.0)], id: \.0) { name, height in
                        Button(name) { targetHeight = height }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                    }
                }
                .font(.footnote)
                zoomPicker
            case .tilt:
                HeightRow(title: "Height of the iPhone", height: $phoneHeight, range: 0.1...100)
                zoomPicker
            }
        } footer: {
            Text(method.advice)
        }
    }

    private var zoomPicker: some View {
        Picker("Zoom", selection: $zoom) {
            ForEach([1.0, 2, 4, 8], id: \.self) { Text("\(Int($0))×").tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

private struct HeightRow: View {
    let title: String
    @Binding var height: Double
    let range: ClosedRange<Double>
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: $height, format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .focused($isFocused)
                    .frame(maxWidth: 80)
                Text("m")
            }
        }
        .onChange(of: isFocused) { if !isFocused { height = min(max(height, range.lowerBound), range.upperBound) } }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isFocused {
                    Spacer()
                    Button("Done") { isFocused = false }
                }
            }
        }
    }
}

private struct Crosshair: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).strokeBorder(.yellow, lineWidth: 2).frame(width: 34, height: 34)
            Circle().fill(.yellow).frame(width: 4, height: 4)
        }
        .accessibilityHidden(true)
    }
}

/// Corrects the angle between the lenses with a target whose distance is known.
private struct CalibrationView: View {
    let finder: Rangefinder
    @Environment(\.dismiss) private var dismiss
    @State private var distance = 4.0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("It's very far away") { finish(nil) }
                } header: {
                    Text("Far target")
                } footer: {
                    Text("The easiest way. Before you open this page, aim at a building or hill at least 1 km away.")
                }
                Section {
                    if let reference = finder.lidarReference {
                        Button("Use the LiDAR distance, \(RangeEstimate.describe(reference))") { finish(reference) }
                    }
                    HeightRow(title: "Distance", height: $distance, range: 0.5...1000)
                    Button("It's this far away") { finish(distance) }
                } header: {
                    Text("Known distance")
                } footer: {
                    Text("Measure a wall with some detail using LiDAR, at 3 to 4 m, then aim the two lenses at the same spot without moving.")
                }
                if finder.isCalibrated {
                    Button("Go back to the factory setting", role: .destructive) {
                        finder.removeCalibration()
                        dismiss()
                    }
                }
            }
            .disabled(!finder.canCalibrate && !finder.isCalibrated)
            .navigationTitle("Match the lenses")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .safeAreaInset(edge: .bottom) {
                if !finder.canCalibrate {
                    ProblemLabel("Aim at something with detail and wait for a distance first.").padding()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func finish(_ distance: Double?) {
        guard finder.canCalibrate else { return }
        finder.calibrate(distance: distance)
        dismiss()
    }
}
