import SwiftUI

// A look modelled on the tricorder in Star Trek: The Next Generation: a gray handheld device
// with a small screen, indicator lights and labeled keys that choose what the screen shows.

enum TricorderStyle {
    static let casing = Color(red: 0.30, green: 0.32, blue: 0.35)
    static let casingLight = Color(red: 0.42, green: 0.44, blue: 0.47)
    static let casingDark = Color(red: 0.17, green: 0.18, blue: 0.20)
    static let panel = Color(red: 0.10, green: 0.11, blue: 0.12)
    static let screen = Color(red: 0.01, green: 0.05, blue: 0.08)
    static let print = Color(white: 0.86)

    static let amber = Color(red: 1.00, green: 0.72, blue: 0.25)
    static let glow = Color(red: 0.55, green: 0.95, blue: 0.85)
    static let violet = Color(red: 0.78, green: 0.66, blue: 1.00)
    static let green = Color(red: 0.35, green: 0.95, blue: 0.40)
    static let red = Color(red: 1.00, green: 0.33, blue: 0.27)

    static let rowColors = RowColors(title: amber, label: violet, value: glow)
}

private extension ReadingGroup {
    /// GEO, MET, BIO and ID are on the real prop. The others follow its style.
    var key: String {
        switch self {
        case .speed: "VEL"
        case .position: "GEO"
        case .compass: "NAV"
        case .fused: "F1"
        case .raw: "F2"
        case .barometer: "MET"
        case .steps: "BIO"
        case .device: "ID"
        }
    }
}

/// The two halves of the device. The upper one holds the screen and the lower one the keys.
struct TricorderCasing<Screen: View, Controls: View>: View {
    @ViewBuilder var screen: Screen
    @ViewBuilder var controls: Controls

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                StatusStrip()
                HStack(spacing: 8) {
                    screen
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(TricorderStyle.screen)
                        .clipShape(.rect(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(.black, lineWidth: 3)
                        }
                    SensorLights()
                }
            }
            .padding(12)
            .background(half(top: 26, bottom: 6))

            // The hinge the device folds at.
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule()
                        .fill(LinearGradient(
                            colors: [TricorderStyle.casingDark, TricorderStyle.casingLight, TricorderStyle.casingDark],
                            startPoint: .top, endPoint: .bottom
                        ))
                        .padding(.horizontal, 3)
                }
            }
            .frame(height: 12)
            .padding(.horizontal, 24)
            .background(.black)
            .accessibilityHidden(true)

            controls
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(half(top: 6, bottom: 26))
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .background(.black)
    }

    private func half(top: CGFloat, bottom: CGFloat) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom, topTrailingRadius: top
        )
        return shape
            .fill(LinearGradient(
                colors: [TricorderStyle.casingLight, TricorderStyle.casing, TricorderStyle.casing],
                startPoint: .top, endPoint: .bottom
            ))
            .overlay { shape.strokeBorder(TricorderStyle.casingDark, lineWidth: 2) }
    }
}

private struct Light: View {
    let color: Color
    let isOn: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2)
        // Even an invisible shadow takes work to draw, and there are many of these.
        if isOn {
            shape.fill(color).shadow(color: color, radius: 5)
        } else {
            shape.fill(color.opacity(0.18))
        }
    }
}

/// The power light and the row of lights that sweeps while the device is scanning.
private struct StatusStrip: View {
    @Environment(Sensors.self) private var sensors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let count = 12
        let sweep = Int(sensors.now.timeIntervalSinceReferenceDate * 8) % (2 * count - 2)
        let position = sweep < count ? sweep : 2 * count - 2 - sweep
        HStack(spacing: 10) {
            Text("PWR")
            Light(color: TricorderStyle.green, isOn: true).frame(width: 16, height: 7)
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { index in
                    Light(color: TricorderStyle.red, isOn: !reduceMotion && abs(index - position) < 2)
                        .frame(height: 7)
                }
            }
            .padding(6)
            .background(TricorderStyle.panel, in: .rect(cornerRadius: 4))
            Text("SCAN")
        }
        .condensedFont(.caption2, weight: .bold)
        .foregroundStyle(TricorderStyle.print)
        .accessibilityHidden(true)
    }
}

/// Each light is on while its sensor delivers readings.
private struct SensorLights: View {
    @Environment(Sensors.self) private var sensors

    var body: some View {
        let hasFix = sensors.location.location.map { sensors.second.timeIntervalSince($0.timestamp) < 10 } ?? false
        VStack(spacing: 14) {
            light("ALPHA", sensor: "GPS", color: TricorderStyle.green, isOn: hasFix)
            light("BETA", sensor: "Motion", color: TricorderStyle.amber, isOn: sensors.motion.fused != nil)
            light("DELTA", sensor: "Barometer", color: TricorderStyle.glow, isOn: sensors.motion.barometer.pressure != nil)
            light("GAMMA", sensor: "Compass", color: TricorderStyle.violet, isOn: sensors.location.heading != nil)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .frame(width: 40)
    }

    private func light(_ name: String, sensor: String, color: Color, isOn: Bool) -> some View {
        VStack(spacing: 3) {
            Light(color: color, isOn: isOn).frame(width: 26, height: 14)
            Text(name)
                .font(.system(size: 10, weight: .bold))
                .fontWidth(.condensed)
                .foregroundStyle(TricorderStyle.print)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sensor) \(isOn ? "receiving" : "not receiving")")
    }
}

/// A labeled group of keys on the lower half.
struct TricorderKeys<Key: Hashable>: View {
    let title: String
    let keys: [(key: Key, label: String, name: String)]
    @Binding var selection: Key

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .condensedFont(.caption2, weight: .bold)
                .foregroundStyle(TricorderStyle.print)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                ForEach(keys, id: \.key) { item in
                    let isSelected = item.key == selection
                    Button {
                        selection = item.key
                    } label: {
                        VStack(spacing: 5) {
                            Light(color: TricorderStyle.amber, isOn: isSelected).frame(width: 22, height: 5)
                            Text(item.label)
                                .condensedFont(.headline, weight: .bold)
                                .foregroundStyle(isSelected ? TricorderStyle.amber : TricorderStyle.print)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(TricorderStyle.panel, in: .rect(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(TricorderStyle.casingDark, lineWidth: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// What the LIBRARY keys switch the screen between.
enum TricorderLibrary {
    case readings, plot

    static let keys: [(key: TricorderLibrary, label: String, name: String)] = [
        (.readings, "A", "Show readings"), (.plot, "B", "Show acceleration plot"),
    ]
}

struct TricorderPlotScreen: View {
    var body: some View {
        AccelerationPlot(colors: TricorderStyle.rowColors, height: nil).padding(14)
    }
}

/// The tricorder version of a page of readings. The screen shows one section at a time.
struct TricorderReadingsPage: View {
    let groups: [ReadingGroup]
    let footer: (ReadingGroup) -> String?
    @State private var group: ReadingGroup
    @State private var library = TricorderLibrary.readings

    init(groups: [ReadingGroup], footer: @escaping (ReadingGroup) -> String?) {
        self.groups = groups
        self.footer = footer
        _group = State(initialValue: groups[0])
    }

    var body: some View {
        TricorderCasing {
            switch library {
            case .readings: readings
            case .plot: TricorderPlotScreen()
            }
        } controls: {
            HStack(alignment: .top, spacing: 16) {
                TricorderKeys(
                    title: "DEVICE INPUT",
                    keys: groups.map { (key: $0, label: $0.key, name: "Show \($0.title)") },
                    selection: Binding(get: { group }, set: { group = $0; library = .readings })
                )
                TricorderKeys(title: "LIBRARY", keys: TricorderLibrary.keys, selection: $library)
                    .frame(width: 116)
            }
        }
    }

    private var readings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(group.title.uppercased())
                    .condensedFont(.headline, weight: .bold)
                    .foregroundStyle(TricorderStyle.screen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TricorderStyle.amber)
                    .accessibilityAddTraits(.isHeader)
                SimulatorNote()
                if group == .speed {
                    TricorderSpeed()
                } else {
                    ForEach(group.readings) { ReadingRow(reading: $0) }
                }
                if let footer = footer(group) {
                    Text(footer).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
        .id(group)
    }
}

private struct TricorderSpeed: View {
    @Environment(Sensors.self) private var sensors

    var body: some View {
        @Bindable var sensors = sensors
        let speed = sensors.speed
        VStack(alignment: .leading, spacing: 12) {
            Text(format(speed.map(sensors.speedUnit.convert), decimals: 1))
                .font(.system(size: 96, weight: .bold))
                .fontWidth(.condensed)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(TricorderStyle.glow)
                .shadow(color: TricorderStyle.glow.opacity(0.6), radius: 10)
            Text(sensors.speedCaption)
                .font(.subheadline)
                .foregroundStyle(TricorderStyle.violet)
            Picker("Speed unit", selection: $sensors.speedUnit) {
                ForEach(SpeedUnit.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}
