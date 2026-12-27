import SwiftUI

/// A list of related readings. Touch and hold a row to put it on the custom page.
struct ReadingsPage: View {
    let title: String
    let groups: [ReadingGroup]
    @Environment(Sensors.self) private var sensors
    @Environment(\.displayMode) private var displayMode
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack {
            Group {
                switch displayMode {
                case .standard:
                    list
                case .lcars:
                    LCARSReadingsPage(title: title, groups: groups) { footer(for: $0) }
                case .tricorder:
                    TricorderReadingsPage(groups: groups) { footer(for: $0) }
                case .trail:
                    TrailReadingsPage(groups: groups) { footer(for: $0) }
                }
            }
            // The LCARS frame has the title in it.
            .navigationTitle(displayMode == .lcars ? "" : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
            }
        }
        .needsSensors(displayMode.needs.union(groups.reduce(into: []) { $0.formUnion($1.needs) }))
        // Outside the switch, so that choosing a mode doesn't close the sheet.
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
    }

    private var list: some View {
        List {
            SimulatorNote()
            ForEach(groups) { group in
                Section {
                    if group == .speed {
                        SpeedView()
                    } else {
                        ForEach(group.readings) { ReadingRow(reading: $0) }
                    }
                } header: {
                    Text(group.title)
                } footer: {
                    if let footer = footer(for: group) { Text(footer) }
                }
            }
        }
    }

    private func footer(for group: ReadingGroup) -> String? {
        switch group {
        case .fused:
            "iOS merges the accelerometer, gyroscope and magnetometer to work these out."
        case .barometer, .steps:
            sensors.motion.isDenied ? "Motion & Fitness access is off for this app in Settings." : nil
        case .device:
            sensors.device.microphoneProblem
                ?? "The screen goes dark while the proximity sensor is covered. Sound is measured, never saved."
        default:
            nil
        }
    }
}

struct SimulatorNote: View {
    var body: some View {
        #if targetEnvironment(simulator)
        Text("Simulator: motion, barometer and step values are samples.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        #endif
    }
}

private struct SpeedView: View {
    @Environment(Sensors.self) private var sensors

    var body: some View {
        @Bindable var sensors = sensors
        let speed = sensors.speed
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(format(speed.map(sensors.speedUnit.convert), decimals: 1))
                    .font(.system(size: 76, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(sensors.speedUnit.rawValue)
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Text(sensors.speedCaption)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Picker("Speed unit", selection: $sensors.speedUnit) {
                ForEach(SpeedUnit.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

struct ReadingRow: View {
    let reading: Reading
    @Environment(Sensors.self) private var sensors
    @Environment(CustomPage.self) private var customPage
    @Environment(\.displayMode) private var displayMode

    var body: some View {
        content
            .contextMenu {
                if customPage.contains(reading) {
                    Button("Remove from My page", systemImage: "minus.circle") { customPage.remove(reading) }
                } else {
                    Button("Add to My page", systemImage: "plus.circle") { customPage.place(reading) }
                }
            }
    }

    @ViewBuilder private var content: some View {
        let value = reading.value(from: sensors)
        if displayMode.usesCondensedCapitals {
            CondensedRow(
                reading: reading, value: value, isOn: sensors.device.power(for: reading),
                colors: displayMode == .lcars ? LCARSStyle.rowColors : TricorderStyle.rowColors
            )
        } else if let isOn = sensors.device.power(for: reading) {
            Toggle(isOn: isOn) {
                LabeledContent(reading.title) { Text(value.parts[0].text).monospacedDigit() }
            }
        } else if value.parts.count == 1 {
            LabeledContent(reading.title) { Text(value.parts[0].text).monospacedDigit() }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(reading.title)
                    Spacer()
                    Text(value.unit).foregroundStyle(.secondary)
                }
                HStack {
                    ForEach(value.parts, id: \.label) { part in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(part.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(part.text)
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
}

extension DeviceSensors {
    /// The on/off switch of a sensor that is off by default, or nil for one that is always on.
    func power(for reading: Reading) -> Binding<Bool>? {
        switch reading {
        case .proximity:
            Binding(get: { self.isProximityOn }, set: { self.setProximity(on: $0) })
        case .soundLevel:
            Binding(get: { self.isMicrophoneOn }, set: { on in Task { await self.setMicrophone(on: on) } })
        default:
            nil
        }
    }
}
