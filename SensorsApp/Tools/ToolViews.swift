import SwiftUI

// Pieces the tools share.

/// One large value.
struct BigReading: View {
    let value: String
    var unit = ""
    var caption = ""
    @Environment(\.displayMode) private var displayMode

    private var design: Font.Design {
        switch displayMode {
        case .standard, .trail: .rounded
        case .lcars, .tricorder: .default
        case .terminal: .monospaced
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value)
                    .font(.system(size: 64, weight: .semibold, design: design))
                    .fontWidth(displayMode.usesCondensedCapitals ? .condensed : .standard)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(displayMode.valueColor)
                if !unit.isEmpty { Text(unit).font(.title2).foregroundStyle(.secondary) }
            }
            if !caption.isEmpty {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        // It would start under the centered caption instead of at the left.
        .listRowSeparator(.hidden, edges: .bottom)
    }
}

/// Why a tool can't work right now.
struct ProblemLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.subheadline)
    }
}

/// Says that the values are made up, because the simulator has no such hardware.
struct SampleNote: View {
    var body: some View {
        #if targetEnvironment(simulator)
        Text("Simulator: these are sample values.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        #endif
    }
}

/// A line through recent values, newest at the right.
struct HistoryPlot: View {
    let values: [Double]
    let range: ClosedRange<Double>
    /// How many values fill the width.
    let capacity: Int
    let label: String
    var height: CGFloat = 110

    var body: some View {
        Canvas { context, size in
            var grid = Path()
            for line in 0...4 {
                let y = size.height * Double(line) / 4
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(.secondary.opacity(0.25)), lineWidth: 1)
            guard values.count > 1 else { return }
            let step = size.width / Double(max(1, capacity - 1))
            let start = size.width - step * Double(values.count - 1)
            var line = Path()
            for (index, value) in values.enumerated() {
                let share = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
                let point = CGPoint(x: start + step * Double(index), y: size.height * (1 - min(1, max(0, share))))
                if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            context.stroke(line, with: .style(.tint), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(label)
    }
}

extension View {
    /// The title and the colors of the chosen display mode.
    func toolStyle(title: String) -> some View { modifier(ToolStyle(title: title)) }

    /// Runs a sensor only while its page is open and the app is in front.
    func whileVisible(start: @escaping @MainActor () async -> Void, stop: @escaping @MainActor () -> Void) -> some View {
        modifier(WhileVisible(start: start, stop: stop))
    }
}

private struct ToolStyle: ViewModifier {
    let title: String
    @Environment(\.displayMode) private var displayMode

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(displayMode.pageBackground.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct WhileVisible: ViewModifier {
    let start: @MainActor () async -> Void
    let stop: @MainActor () -> Void
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: scenePhase == .background) {
                if scenePhase == .background { stop() } else { await start() }
            }
            .onDisappear(perform: stop)
    }
}
