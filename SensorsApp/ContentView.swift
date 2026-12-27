import CoreLocation
import SwiftUI

struct ContentView: View {
    @State private var motion = MotionSensors()
    @State private var location = LocationSensor()
    @State private var device = DeviceSensors()
    @State private var now = Date.now
    @AppStorage("speedUnit") private var speedUnit = SpeedUnit.kilometersPerHour
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                #if targetEnvironment(simulator)
                Text("Simulator: motion, barometer and step values are samples.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                #endif
                speedSection
                gpsSection
                compassSection
                fusedSection
                rawSection
                barometerSection
                stepsSection
                deviceSection
            }
            .navigationTitle("Sensors")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            motion.start()
            location.start()
            device.start()
            while !Task.isCancelled {
                now = .now
                motion.refresh()
                device.refresh()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { device.stopMicrophone() }
        }
    }

    // MARK: Location

    private var speedSection: some View {
        let speed = location.currentSpeed(at: now)
        return Section {
            VStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(format(speed.map(speedUnit.convert), decimals: 1))
                        .font(.system(size: 76, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text(speedUnit.rawValue)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Text(speedCaption(speed))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Picker("Speed unit", selection: $speedUnit) {
                    ForEach(SpeedUnit.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        } header: {
            Text("GPS speed")
        }
    }

    private func speedCaption(_ speed: Double?) -> String {
        if location.isDenied { return "Location access is off for this app in Settings." }
        if location.isApproximate { return "Turn on Precise Location for this app in Settings to get speed." }
        guard speed != nil else { return "Waiting for GPS. It works best outdoors." }
        guard let accuracy = location.location?.speedAccuracy.validReading else { return "Accuracy unknown" }
        return "± \(format(speedUnit.convert(metersPerSecond: accuracy), decimals: 1, unit: speedUnit.rawValue))"
    }

    private var gpsSection: some View {
        let fix = location.location
        let hasPosition = (fix?.horizontalAccuracy ?? -1) >= 0
        let hasAltitude = (fix?.verticalAccuracy ?? -1) > 0
        return Section("GPS position") {
            ValueRow("Latitude", format(hasPosition ? fix?.coordinate.latitude : nil, decimals: 6, unit: "°"))
            ValueRow("Longitude", format(hasPosition ? fix?.coordinate.longitude : nil, decimals: 6, unit: "°"))
            ValueRow("Position accuracy", accuracy(fix?.horizontalAccuracy.validReading, unit: "m"))
            ValueRow("Altitude", format(hasAltitude ? fix?.altitude : nil, decimals: 1, unit: "m"))
            ValueRow("Altitude accuracy", accuracy(hasAltitude ? fix?.verticalAccuracy : nil, unit: "m"))
            ValueRow("Direction of travel", format(fix?.course.validReading, decimals: 0, unit: "°"))
            ValueRow("Building floor", fix?.floor.map { "\($0.level)" } ?? noReading)
            ValueRow("Last fix", format(fix.map { max(0, now.timeIntervalSince($0.timestamp)) }, decimals: 0, unit: "s ago"))
        }
    }

    private var compassSection: some View {
        Section("Compass") {
            ValueRow("True north heading", format(location.heading?.trueHeading.validReading, decimals: 0, unit: "°"))
            ValueRow("Magnetic heading", format(location.heading?.magneticHeading.validReading, decimals: 0, unit: "°"))
            ValueRow("Accuracy", accuracy(location.heading?.headingAccuracy.validReading, unit: "°"))
        }
    }

    // MARK: Motion

    private var fusedSection: some View {
        let fused = motion.fused
        return Section {
            VectorRow("Attitude", unit: "°", fused?.rollPitchYaw, decimals: 1, labels: ["Roll", "Pitch", "Yaw"])
            ComponentsRow("Attitude quaternion", unit: "", components: [
                ("W", fused?.quaternion.w), ("X", fused?.quaternion.x),
                ("Y", fused?.quaternion.y), ("Z", fused?.quaternion.z),
            ], decimals: 3)
            VectorRow("Rotation rate", unit: "rad/s", fused?.rotationRate)
            VectorRow("Gravity", unit: "g", fused?.gravity)
            VectorRow("Acceleration without gravity", unit: "g", fused?.userAcceleration)
            VectorRow("Calibrated magnetic field", unit: "µT", fused?.magneticField, decimals: 1)
            ValueRow("Magnetic calibration", fused?.magneticFieldAccuracy ?? noReading)
            ValueRow("Heading", format(fused?.heading, decimals: 0, unit: "°"))
        } header: {
            Text("Motion, combined by iOS")
        } footer: {
            Text("iOS merges the accelerometer, gyroscope and magnetometer to work these out.")
        }
    }

    private var rawSection: some View {
        Section("Motion, raw sensors") {
            VectorRow("Accelerometer", unit: "g", motion.raw.acceleration)
            VectorRow("Gyroscope", unit: "rad/s", motion.raw.rotationRate)
            VectorRow("Magnetometer", unit: "µT", motion.raw.magneticField, decimals: 1)
        }
    }

    private var barometerSection: some View {
        Section {
            ValueRow("Air pressure", format(motion.barometer.pressure, decimals: 1, unit: "hPa"))
            ValueRow("Height change since opening", format(motion.barometer.relativeAltitude, unit: "m"))
            ValueRow("Altitude above sea level", format(motion.barometer.absoluteAltitude, decimals: 1, unit: "m"))
            ValueRow("Altitude accuracy", accuracy(motion.barometer.absoluteAltitudeAccuracy, unit: "m"))
        } header: {
            Text("Barometer")
        } footer: {
            motionDeniedNote
        }
    }

    private var stepsSection: some View {
        let steps = motion.steps
        return Section {
            ValueRow("Activity", motion.activity?.name ?? noReading)
            ValueRow("Confidence", motion.activity?.confidence ?? noReading)
            ValueRow("Steps since opening", steps.map { "\($0.count)" } ?? noReading)
            ValueRow("Distance", format(steps?.distance, decimals: 0, unit: "m"))
            ValueRow("Floors up", steps?.floorsUp.map { "\($0)" } ?? noReading)
            ValueRow("Floors down", steps?.floorsDown.map { "\($0)" } ?? noReading)
            ValueRow("Pace", format(steps?.pace, unit: "s/m"))
            ValueRow("Cadence", format(steps?.cadence, decimals: 1, unit: "steps/s"))
        } header: {
            Text("Steps and activity")
        } footer: {
            motionDeniedNote
        }
    }

    @ViewBuilder private var motionDeniedNote: some View {
        if motion.isDenied {
            Text("Motion & Fitness access is off for this app in Settings.")
        }
    }

    // MARK: Device

    private var deviceSection: some View {
        Section {
            ValueRow("Battery", format(device.batteryLevel, decimals: 0, unit: "%"))
            ValueRow("Power", device.batteryState)
            ValueRow("Temperature state", device.thermalState)
            ValueRow("Orientation", device.orientation)
            ValueRow("Screen brightness", format(device.brightness, decimals: 0, unit: "%"))
            Toggle("Proximity sensor", isOn: Binding(
                get: { device.isProximityOn },
                set: { device.setProximity(on: $0) }
            ))
            if device.isProximityOn {
                ValueRow("Proximity", device.isNear ? "Near" : "Clear")
                ValueRow("Times covered", "\(device.timesCovered)")
            }
            Toggle("Microphone level", isOn: Binding(
                get: { device.isMicrophoneOn },
                set: { on in Task { await device.setMicrophone(on: on) } }
            ))
            if device.isMicrophoneOn {
                ValueRow("Sound level", format(device.soundLevel, decimals: 0, unit: "dBFS"))
            }
        } header: {
            Text("Device")
        } footer: {
            Text(device.microphoneProblem
                ?? "The screen goes dark while the proximity sensor is covered. Sound is measured, never saved.")
        }
    }

    private func accuracy(_ value: Double?, unit: String) -> String {
        value == nil ? noReading : "± " + format(value, decimals: 0, unit: unit)
    }
}

// MARK: Rows

private struct ValueRow: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        LabeledContent(title) {
            Text(value).monospacedDigit()
        }
    }
}

private struct ComponentsRow: View {
    let title: String
    let unit: String
    let components: [(label: String, value: Double?)]
    let decimals: Int

    init(_ title: String, unit: String, components: [(label: String, value: Double?)], decimals: Int) {
        self.title = title
        self.unit = unit
        self.components = components
        self.decimals = decimals
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(unit).foregroundStyle(.secondary)
            }
            HStack {
                ForEach(components, id: \.label) { component in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(component.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(format(component.value, decimals: decimals))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct VectorRow: View {
    let title: String
    let unit: String
    let vector: Vector?
    let decimals: Int
    let labels: [String]

    init(_ title: String, unit: String, _ vector: Vector?, decimals: Int = 3, labels: [String] = ["X", "Y", "Z"]) {
        self.title = title
        self.unit = unit
        self.vector = vector
        self.decimals = decimals
        self.labels = labels
    }

    var body: some View {
        ComponentsRow(
            title, unit: unit,
            components: Array(zip(labels, [vector?.x, vector?.y, vector?.z])).map { (label: $0.0, value: $0.1) },
            decimals: decimals
        )
    }
}

#Preview {
    ContentView()
}
