import SwiftUI

// The optional look, modelled on the tricorder screens in Star Trek: The Next Generation.

extension EnvironmentValues {
    private struct TricorderKey: EnvironmentKey {
        static let defaultValue = false
    }

    var isTricorder: Bool {
        get { self[TricorderKey.self] }
        set { self[TricorderKey.self] = newValue }
    }
}

enum TricorderStyle {
    static let orange = Color(red: 1.00, green: 0.60, blue: 0.20)
    static let peach = Color(red: 1.00, green: 0.80, blue: 0.60)
    static let lilac = Color(red: 0.80, green: 0.60, blue: 0.80)
    static let blue = Color(red: 0.60, green: 0.70, blue: 1.00)
    static let red = Color(red: 0.85, green: 0.42, blue: 0.40)
    static let palette = [orange, lilac, blue, peach, red]

    static let sidebarWidth: CGFloat = 58

    static func color(_ index: Int) -> Color { palette[index % palette.count] }

    static func color(for group: ReadingGroup) -> Color {
        color(ReadingGroup.allCases.firstIndex(of: group) ?? 0)
    }
}

extension View {
    func tricorderFont(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> some View {
        font(.system(style, weight: weight)).fontWidth(.condensed)
    }
}

private extension ReadingGroup {
    var code: String {
        switch self {
        case .speed: "SPD"
        case .position: "POS"
        case .compass: "NAV"
        case .fused: "MOT"
        case .raw: "RAW"
        case .barometer: "ATM"
        case .steps: "BIO"
        case .device: "SYS"
        }
    }
}

// MARK: Frame

/// A bar that turns down into the sidebar with a rounded corner.
private struct Elbow: Shape {
    let limb: CGFloat
    let bar: CGFloat

    func path(in rect: CGRect) -> Path {
        let outer = min(40, rect.height)
        let inner = min(20, rect.height - bar)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.maxY))
        path.addArc(
            tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: rect.maxX, y: 0), radius: outer
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: bar))
        path.addArc(
            tangent1End: CGPoint(x: limb, y: bar), tangent2End: CGPoint(x: limb, y: rect.maxY), radius: inner
        )
        path.addLine(to: CGPoint(x: limb, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct TricorderHeader: View {
    let title: String

    var body: some View {
        let bar: CGFloat = 18
        ZStack(alignment: .bottomTrailing) {
            HStack(alignment: .top, spacing: 5) {
                Elbow(limb: TricorderStyle.sidebarWidth, bar: bar).fill(TricorderStyle.orange)
                Rectangle().fill(TricorderStyle.lilac).frame(width: 46, height: bar)
                UnevenRoundedRectangle(bottomTrailingRadius: bar / 2, topTrailingRadius: bar / 2)
                    .fill(TricorderStyle.blue)
                    .frame(width: 26, height: bar)
            }
            Text(title.uppercased())
                .tricorderFont(.largeTitle, weight: .bold)
                .foregroundStyle(TricorderStyle.peach)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(height: 68)
    }
}

/// The tricorder version of a page of readings. The sidebar blocks jump to a section.
struct TricorderReadingsPage: View {
    let title: String
    let groups: [ReadingGroup]
    let footer: (ReadingGroup) -> String?

    var body: some View {
        VStack(spacing: 5) {
            TricorderHeader(title: title)
            ScrollViewReader { scroll in
                HStack(alignment: .top, spacing: 12) {
                    sidebar(scroll)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            SimulatorNote()
                            if groups.contains(.fused) { TricorderTrace() }
                            ForEach(groups) { section($0).id($0) }
                        }
                        .padding(.vertical, 8)
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
        .padding(.horizontal, 12)
        .background(.black)
    }

    private func sidebar(_ scroll: ScrollViewProxy) -> some View {
        VStack(spacing: 5) {
            ForEach(groups) { group in
                Button {
                    withAnimation { scroll.scrollTo(group, anchor: .top) }
                } label: {
                    Text(group.code)
                        .tricorderFont(.subheadline, weight: .bold)
                        .foregroundStyle(.black)
                        .padding(6)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .bottomTrailing)
                        .background(TricorderStyle.color(for: group))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Go to \(group.title)")
            }
            Rectangle().fill(TricorderStyle.orange).accessibilityHidden(true)
        }
        .frame(width: TricorderStyle.sidebarWidth)
    }

    private func section(_ group: ReadingGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(group.title.uppercased())
                    .tricorderFont(.headline, weight: .bold)
                    .foregroundStyle(TricorderStyle.color(for: group))
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                Capsule().fill(TricorderStyle.color(for: group)).frame(height: 8)
            }
            if group == .speed {
                TricorderSpeed()
            } else {
                ForEach(group.readings) { ReadingRow(reading: $0) }
            }
            if let footer = footer(group) {
                Text(footer).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Readings

struct TricorderRow: View {
    let reading: Reading
    let value: ReadingValue
    let isOn: Binding<Bool>?

    var body: some View {
        HStack(alignment: isOn == nil ? .firstTextBaseline : .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(reading.title.uppercased())
                    .tricorderFont(.subheadline, weight: .medium)
                    .foregroundStyle(TricorderStyle.orange)
                if value.parts.count > 1 {
                    HStack {
                        ForEach(value.parts, id: \.label) { part in
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(part.label.uppercased())
                                    .tricorderFont(.caption)
                                    .foregroundStyle(TricorderStyle.lilac)
                                Text(part.text)
                                    .tricorderFont(.title3)
                                    .monospacedDigit()
                                    .foregroundStyle(TricorderStyle.blue)
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if value.parts.count > 1 {
                Text(value.unit)
                    .tricorderFont(.subheadline)
                    .foregroundStyle(TricorderStyle.lilac)
            } else {
                Text(value.parts[0].text)
                    .tricorderFont(.title3)
                    .monospacedDigit()
                    .foregroundStyle(TricorderStyle.blue)
                    .multilineTextAlignment(.trailing)
            }
            if let isOn {
                Toggle(reading.title, isOn: isOn).labelsHidden().padding(.trailing, 2)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: isOn == nil ? .combine : .contain)
    }
}

private struct TricorderSpeed: View {
    @Environment(Sensors.self) private var sensors

    var body: some View {
        let speed = sensors.location.currentSpeed(at: sensors.now)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(format(speed.map(sensors.speedUnit.convert), decimals: 1))
                    .font(.system(size: 92, weight: .bold))
                    .fontWidth(.condensed)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(TricorderStyle.peach)
                Text(sensors.speedUnit.rawValue.uppercased())
                    .tricorderFont(.title2)
                    .foregroundStyle(TricorderStyle.lilac)
            }
            .accessibilityElement(children: .combine)
            Text(sensors.speedCaption)
                .font(.subheadline)
                .foregroundStyle(TricorderStyle.blue)
            HStack(spacing: 5) {
                ForEach(SpeedUnit.allCases) { unit in
                    let isSelected = unit == sensors.speedUnit
                    Button {
                        sensors.speedUnit = unit
                    } label: {
                        Text(unit.rawValue.uppercased())
                            .tricorderFont(.subheadline, weight: .bold)
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(isSelected ? TricorderStyle.orange : TricorderStyle.lilac.opacity(0.55))
                            .clipShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }
}

/// A live plot of acceleration without gravity over the last few seconds.
struct TricorderTrace: View {
    @Environment(Sensors.self) private var sensors

    var body: some View {
        let trace = sensors.accelerationTrace
        let axes: [(name: String, color: Color, value: (Vector) -> Double)] = [
            ("X", TricorderStyle.orange, { $0.x }),
            ("Y", TricorderStyle.lilac, { $0.y }),
            ("Z", TricorderStyle.blue, { $0.z }),
        ]
        // Small movements stay visible, and hard shakes still fit.
        let peak = trace.reduce(0.05) { max($0, abs($1.x), abs($1.y), abs($1.z)) }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("ACCELERATION")
                    .foregroundStyle(TricorderStyle.peach)
                ForEach(axes, id: \.name) { Text($0.name).foregroundStyle($0.color) }
                Spacer()
                Text("± \(format(peak, unit: "g"))")
                    .monospacedDigit()
                    .foregroundStyle(TricorderStyle.peach)
            }
            .tricorderFont(.caption, weight: .bold)
            Canvas { context, size in
                var grid = Path()
                for line in 0...4 {
                    let y = size.height * Double(line) / 4
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(grid, with: .color(TricorderStyle.blue.opacity(0.25)), lineWidth: 1)

                let step = size.width / Double(Sensors.traceLength - 1)
                let start = size.width - step * Double(trace.count - 1)
                for axis in axes {
                    var line = Path()
                    for (index, sample) in trace.enumerated() {
                        let point = CGPoint(
                            x: start + step * Double(index),
                            y: size.height / 2 * (1 - axis.value(sample) / peak)
                        )
                        if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
                    }
                    context.stroke(line, with: .color(axis.color), lineWidth: 2)
                }
            }
            .frame(height: 96)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Acceleration plot")
    }
}

// MARK: Setting

struct SettingsButton: View {
    @State private var isShowingSettings = false

    var body: some View {
        Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
    }
}

private struct SettingsView: View {
    @AppStorage("tricorderStyle") private var tricorderStyle = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Tricorder mode", isOn: $tricorderStyle)
                } footer: {
                    Text("Shows the readings like a 24th-century scanner. The measurements stay the same.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(tricorderStyle ? .dark : nil)
    }
}
