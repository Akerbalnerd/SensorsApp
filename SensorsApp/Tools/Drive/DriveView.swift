import SwiftUI

struct DriveView: View {
    @Environment(Sensors.self) private var sensors
    @Environment(DriveSession.self) private var drive
    @Environment(\.displayMode) private var displayMode

    var body: some View {
        @Bindable var drive = drive
        List {
            if displayMode == .trail {
                TrailHero(kind: .speed, height: 260)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } else {
                Section { speed }
            }
            Section {
                Picker("Time", selection: $drive.target) {
                    ForEach(SprintTarget.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                sprint
            } footer: {
                Text("Stop completely and the timer arms itself. GPS gives about one speed a second, so expect the time to be off by a few tenths.")
            }
            Section {
                ForceMeter(force: drive.force)
                    .frame(height: 210)
                    .frame(maxWidth: .infinity)
                LabeledContent("Strongest speeding up", value: format(drive.strongest.speedingUp, unit: "g"))
                LabeledContent("Strongest braking", value: format(drive.strongest.braking, unit: "g"))
                LabeledContent("Strongest turn", value: format(drive.strongest.turning, unit: "g"))
                LabeledContent("Top speed", value: format(
                    drive.topSpeed.map(sensors.speedUnit.convert), decimals: 1, unit: sensors.speedUnit.rawValue))
            } header: {
                Text("G-force")
            } footer: {
                Text("Fix the iPhone in a mount with the screen facing the back of the car, or lay it flat with its top toward the front. Set it up before you drive.")
            }
        }
        .monospacedDigit()
        .toolStyle(title: "Drive")
        .needsSensors([.location, .fusedMotion])
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Reset") { drive.reset() }
            }
        }
    }

    private var speed: some View {
        let speed = sensors.speed
        return BigReading(
            value: format(speed.map(sensors.speedUnit.convert), decimals: 0), unit: sensors.speedUnit.rawValue,
            caption: sensors.speedCaption)
    }

    @ViewBuilder private var sprint: some View {
        switch drive.timer.phase {
        case .waitingForStop:
            BigReading(value: noReading, unit: "s", caption: "Stop first to time a run")
        case .ready:
            BigReading(value: "0.0", unit: "s", caption: "Ready. Go when it's safe.")
        case .running(let start):
            BigReading(value: format(max(0, sensors.now.timeIntervalSince(start)), decimals: 1), unit: "s", caption: "Timing")
        case .finished(let seconds):
            BigReading(value: format(seconds, decimals: 1), unit: "s", caption: drive.target.title)
        }
    }
}

/// A dot that moves the way you are pushed: down when speeding up, left in a right turn.
private struct ForceMeter: View {
    let force: CarForce?

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2 - 4
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func circle(_ share: Double) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius * share, y: center.y - radius * share,
                                       width: 2 * radius * share, height: 2 * radius * share))
            }
            for share in [0.5, 1] { context.stroke(circle(share), with: .color(.secondary.opacity(0.4)), lineWidth: 1) }
            var cross = Path()
            cross.move(to: CGPoint(x: center.x - radius, y: center.y))
            cross.addLine(to: CGPoint(x: center.x + radius, y: center.y))
            cross.move(to: CGPoint(x: center.x, y: center.y - radius))
            cross.addLine(to: CGPoint(x: center.x, y: center.y + radius))
            context.stroke(cross, with: .color(.secondary.opacity(0.4)), lineWidth: 1)
            for (label, share) in [("0.5 g", 0.5), ("1 g", 1.0)] {
                context.draw(Text(label).font(.caption2).foregroundStyle(.secondary),
                             at: CGPoint(x: center.x + 4, y: center.y - radius * share + 8), anchor: .leading)
            }
            guard let force else { return }
            // Past 1 g the dot stays on the edge.
            let scale = radius / max(1, force.strength)
            let dot = CGPoint(x: center.x - force.right * scale, y: center.y + force.forward * scale)
            context.fill(Path(ellipseIn: CGRect(x: dot.x - 9, y: dot.y - 9, width: 18, height: 18)), with: .style(.tint))
        }
        .accessibilityElement()
        .accessibilityLabel("G-force")
        .accessibilityValue(format(force?.strength, unit: "g"))
    }
}
