import SwiftUI

// A look modelled on LCARS, the computer screens in Star Trek: The Next Generation.

enum LCARSStyle {
    static let orange = Color(red: 1.00, green: 0.60, blue: 0.20)
    static let peach = Color(red: 1.00, green: 0.80, blue: 0.60)
    static let lilac = Color(red: 0.80, green: 0.60, blue: 0.80)
    static let blue = Color(red: 0.60, green: 0.70, blue: 1.00)
    static let red = Color(red: 0.85, green: 0.42, blue: 0.40)
    static let palette = [orange, lilac, blue, peach, red]

    static let rowColors = RowColors(title: orange, label: lilac, value: blue)

    static let sidebarWidth: CGFloat = 58

    static func color(_ index: Int) -> Color { palette[index % palette.count] }

    static func color(for group: ReadingGroup) -> Color {
        color(ReadingGroup.allCases.firstIndex(of: group) ?? 0)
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

struct LCARSHeader: View {
    let title: String

    var body: some View {
        let bar: CGFloat = 18
        ZStack(alignment: .bottomTrailing) {
            HStack(alignment: .top, spacing: 5) {
                Elbow(limb: LCARSStyle.sidebarWidth, bar: bar).fill(LCARSStyle.orange)
                Rectangle().fill(LCARSStyle.lilac).frame(width: 46, height: bar)
                UnevenRoundedRectangle(bottomTrailingRadius: bar / 2, topTrailingRadius: bar / 2)
                    .fill(LCARSStyle.blue)
                    .frame(width: 26, height: bar)
            }
            Text(title.uppercased())
                .condensedFont(.largeTitle, weight: .bold)
                .foregroundStyle(LCARSStyle.peach)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(height: 68)
    }
}

/// The LCARS version of a page of readings. The sidebar blocks jump to a section.
struct LCARSReadingsPage: View {
    let title: String
    let groups: [ReadingGroup]
    let footer: (ReadingGroup) -> String?

    var body: some View {
        VStack(spacing: 5) {
            LCARSHeader(title: title)
            ScrollViewReader { scroll in
                HStack(alignment: .top, spacing: 12) {
                    sidebar(scroll)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            SimulatorNote()
                            if groups.contains(.fused) { AccelerationPlot(colors: LCARSStyle.rowColors) }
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
                        .condensedFont(.subheadline, weight: .bold)
                        .foregroundStyle(.black)
                        .padding(6)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .bottomTrailing)
                        .background(LCARSStyle.color(for: group))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Go to \(group.title)")
            }
            Rectangle().fill(LCARSStyle.orange).accessibilityHidden(true)
        }
        .frame(width: LCARSStyle.sidebarWidth)
    }

    private func section(_ group: ReadingGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(group.title.uppercased())
                    .condensedFont(.headline, weight: .bold)
                    .foregroundStyle(LCARSStyle.color(for: group))
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                Capsule().fill(LCARSStyle.color(for: group)).frame(height: 8)
            }
            if group == .speed {
                LCARSSpeed()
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

private struct LCARSSpeed: View {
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
                    .foregroundStyle(LCARSStyle.peach)
                Text(sensors.speedUnit.rawValue.uppercased())
                    .condensedFont(.title2)
                    .foregroundStyle(LCARSStyle.lilac)
            }
            .accessibilityElement(children: .combine)
            Text(sensors.speedCaption)
                .font(.subheadline)
                .foregroundStyle(LCARSStyle.blue)
            HStack(spacing: 5) {
                ForEach(SpeedUnit.allCases) { unit in
                    let isSelected = unit == sensors.speedUnit
                    Button {
                        sensors.speedUnit = unit
                    } label: {
                        Text(unit.rawValue.uppercased())
                            .condensedFont(.subheadline, weight: .bold)
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(isSelected ? LCARSStyle.orange : LCARSStyle.lilac.opacity(0.55))
                            .clipShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }
}
