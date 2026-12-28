import SwiftUI

/// Turns the Live Activity on and chooses its readings.
struct LiveReadingsView: View {
    @Environment(Sensors.self) private var sensors
    @Environment(FlightSession.self) private var flight
    @Environment(LiveReadings.self) private var live

    var body: some View {
        @Bindable var sensors = sensors
        @Bindable var flight = flight
        List {
            Section {
                Toggle("Show Live Activity", isOn: isOn)
                if let problem = live.problem { ProblemLabel(problem) }
                if sensors.location.isDenied {
                    ProblemLabel("Location access is off for this app in Settings. Without it, the Live Activity stops updating when you leave the app.")
                }
                SampleNote()
            } footer: {
                Text("GPS stays on so that the readings go on while the iPhone is locked. This uses more battery. Closing the app in the app switcher stops the updates.")
            }

            Section("Preview") { LivePreview() }

            Section {
                slot(0, title: "Main reading")
            } footer: {
                Text("Also shown in the Dynamic Island.")
            }
            Section("More readings") {
                ForEach(1..<LiveReadings.slotCount, id: \.self) { slot($0, title: "Reading \($0 + 1)") }
            }
            Section {
                Picker("Speed unit", selection: $sensors.speedUnit) {
                    ForEach(SpeedUnit.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Altitude unit", selection: $flight.altitudeUnit) {
                    ForEach(AltitudeUnit.allCases) { Text($0.rawValue).tag($0) }
                }
            } footer: {
                if live.needsDestination, flight.destination == nil {
                    Text("Choose a destination in the Flight tool to see how much of the flight is left.")
                }
            }
        }
        .toolStyle(title: "Live Activity")
        .needsSensors(live.needs)
    }

    private var isOn: Binding<Bool> {
        Binding(get: { live.isOn }, set: { live.setOn($0, with: sensors) })
    }

    private func slot(_ slot: Int, title: String) -> some View {
        NavigationLink {
            LiveMetricPicker(slot: slot, title: title)
        } label: {
            LabeledContent(title, value: live.slots[slot]?.title ?? "None")
        }
        .accessibilityIdentifier("live-slot-\(slot)")
    }
}

/// Its own view, because it redraws with every new reading.
private struct LivePreview: View {
    @Environment(Sensors.self) private var sensors
    @Environment(FlightSession.self) private var flight
    @Environment(LiveReadings.self) private var live

    var body: some View {
        ReadingsActivityView(state: live.state(from: sensors, flight: flight))
            .listRowInsets(EdgeInsets())
    }
}

private struct LiveMetricPicker: View {
    let slot: Int
    let title: String
    @Environment(LiveReadings.self) private var live
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if slot > 0 { Section { row(nil) } }
            ForEach(LiveMetric.sections, id: \.title) { section in
                Section(section.title) {
                    ForEach(section.metrics) { row($0) }
                }
            }
            Section {} footer: {
                Text("Readings with X, Y and Z show their overall strength.")
            }
        }
        .toolStyle(title: title)
    }

    private func row(_ metric: LiveMetric?) -> some View {
        Button {
            live.choose(metric, for: slot)
            dismiss()
        } label: {
            HStack {
                Text(metric?.title ?? "None").foregroundStyle(.primary)
                Spacer()
                if live.slots[slot] == metric { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!live.canChoose(metric, for: slot))
        .accessibilityAddTraits(live.slots[slot] == metric ? .isSelected : [])
    }
}
