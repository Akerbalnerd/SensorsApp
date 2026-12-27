import SwiftUI

/// A live plot of acceleration without gravity over the last few seconds.
struct AccelerationPlot: View {
    /// The colors of the X, Y and Z lines.
    let colors: RowColors
    /// Nil fills the space there is.
    var height: CGFloat? = 96
    @Environment(Sensors.self) private var sensors

    var body: some View {
        let trace = sensors.accelerationTrace
        let axes: [(name: String, color: Color, value: (Vector) -> Double)] = [
            ("X", colors.title, { $0.x }),
            ("Y", colors.label, { $0.y }),
            ("Z", colors.value, { $0.z }),
        ]
        // Small movements stay visible, and hard shakes still fit.
        let peak = trace.reduce(0.05) { max($0, abs($1.x), abs($1.y), abs($1.z)) }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("ACCELERATION")
                ForEach(axes, id: \.name) { Text($0.name).foregroundStyle($0.color) }
                Spacer()
                Text("± \(format(peak, unit: "g"))").monospacedDigit()
            }
            .condensedFont(.caption, weight: .bold)
            .foregroundStyle(colors.title)
            Canvas { context, size in
                var grid = Path()
                for line in 0...4 {
                    let y = size.height * Double(line) / 4
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(grid, with: .color(colors.value.opacity(0.25)), lineWidth: 1)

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
            .frame(height: height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Acceleration plot")
    }
}
