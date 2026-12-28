import SwiftUI

enum TerminalStyle {
    static let green = Color(red: 0.45, green: 0.95, blue: 0.55)
    static let dimGreen = Color(red: 0.36, green: 0.66, blue: 0.43)
    static let amber = Color(red: 1, green: 0.76, blue: 0.35)
}

/// Every reading on one page as lines of text. It replaces the custom page and the sensor pages in this mode.
struct TerminalPage: View {
    @Binding var isShowingSettings: Bool
    @Environment(Sensors.self) private var sensors
    /// Follows the text size chosen in the iPhone's settings.
    @ScaledMetric(relativeTo: .caption2) private var textScale = 1.0

    private static let lineCount = Reading.allCases.count + ReadingGroup.allCases.count

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(problems, id: \.self) { Text("! \($0)").foregroundStyle(TerminalStyle.amber) }
                        ForEach(ReadingGroup.allCases) { group in
                            Text("# \(group.title.lowercased())")
                                .foregroundStyle(TerminalStyle.amber)
                                .accessibilityLabel(group.title)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.readings) { TerminalLine(reading: $0) }
                        }
                    }
                    .font(.system(size: fontSize(filling: proxy.size), design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Terminal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) { options }
            }
        }
        .needsSensors(DisplayMode.terminal.needs)
    }

    /// The largest text that shows every line at once and doesn't wrap the longest, within what is readable.
    private func fontSize(filling size: CGSize) -> CGFloat {
        let byHeight = size.height / CGFloat(Self.lineCount) / 1.2
        let byWidth = (size.width - 24) / CGFloat(Reading.longestTerminalLine) / 0.62
        return min(15, max(10, min(byHeight, byWidth))) * textScale
    }

    private var problems: [String] {
        var problems: [String] = []
        if sensors.location.isDenied || sensors.location.isApproximate { problems.append(sensors.speedCaption) }
        if sensors.motion.isDenied { problems.append("Motion & Fitness access is off for this app in Settings.") }
        if let problem = sensors.device.microphoneProblem { problems.append(problem) }
        return problems
    }

    /// The controls that the other pages have in their rows.
    private var options: some View {
        @Bindable var sensors = sensors
        return Menu("Options", systemImage: "slider.horizontal.3") {
            ForEach([Reading.soundLevel, .proximity]) { reading in
                if let isOn = sensors.device.power(for: reading) { Toggle(reading.title, isOn: isOn) }
            }
            Picker("Speed unit", selection: $sensors.speedUnit) {
                ForEach(SpeedUnit.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
        }
    }
}

/// Its own view, so that a new value redraws only this line.
private struct TerminalLine: View {
    let reading: Reading
    @Environment(Sensors.self) private var sensors

    var body: some View {
        let value = reading.value(from: sensors)
        (Text(reading.terminalLabel).foregroundStyle(TerminalStyle.dimGreen)
            + Text(value.terminalText).foregroundStyle(TerminalStyle.green))
            .accessibilityLabel("\(reading.title), \(value.terminalText)")
            .accessibilityIdentifier("line-\(reading.rawValue)")
    }
}

extension Reading {
    static let terminalNameWidth = 11
    /// The quaternion, with four numbers.
    static let longestTerminalLine = terminalNameWidth + 4 * 8 + 3

    /// The name filled up with spaces, so that the values line up.
    var terminalLabel: String { terminalName.padding(toLength: Self.terminalNameWidth, withPad: " ", startingAt: 0) }

    /// At most ten characters.
    var terminalName: String {
        switch self {
        case .speed: "speed"
        case .latitude: "lat"
        case .longitude: "lon"
        case .positionAccuracy: "pos.acc"
        case .altitude: "alt"
        case .altitudeAccuracy: "alt.acc"
        case .course: "course"
        case .floor: "floor"
        case .fixAge: "last.fix"
        case .trueHeading: "true"
        case .magneticHeading: "magnetic"
        case .headingAccuracy: "acc"
        case .attitude: "attitude"
        case .quaternion: "quat"
        case .fusedRotationRate: "rotation"
        case .gravity: "gravity"
        case .userAcceleration: "accel"
        case .calibratedMagneticField: "mag.field"
        case .magneticCalibration: "mag.calib"
        case .fusedHeading: "heading"
        case .accelerometer: "accel.raw"
        case .gyroscope: "gyro.raw"
        case .magnetometer: "mag.raw"
        case .pressure: "pressure"
        case .cabinAltitude: "cabin.alt"
        case .relativeAltitude: "height.chg"
        case .absoluteAltitude: "sea.level"
        case .absoluteAltitudeAccuracy: "sea.acc"
        case .activity: "activity"
        case .activityConfidence: "confidence"
        case .steps: "steps"
        case .distance: "distance"
        case .floorsUp: "floors.up"
        case .floorsDown: "floors.dn"
        case .pace: "pace"
        case .cadence: "cadence"
        case .battery: "battery"
        case .power: "power"
        case .thermalState: "thermal"
        case .orientation: "orient"
        case .brightness: "brightness"
        case .proximity: "proximity"
        case .timesCovered: "covered"
        case .soundLevel: "sound"
        }
    }
}

extension ReadingValue {
    /// One line. Numbers with several parts keep their width, so that the text doesn't jump about.
    var terminalText: String {
        guard parts.count > 1 else { return parts[0].text }
        let text = parts.map { part in
            // One letter is enough for roll, pitch and yaw too.
            part.label.prefix(1).lowercased() + String(repeating: " ", count: max(0, 7 - part.text.count)) + part.text
        }
        return (text + [unit]).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
