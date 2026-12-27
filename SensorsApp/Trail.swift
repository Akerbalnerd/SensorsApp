import SwiftUI

// A look inspired by the illustrated displays in Rivian's vehicles. The artwork is drawn here from scratch.

enum TrailStyle {
    static let background = adaptive(light: (0.95, 0.94, 0.91), dark: (0.06, 0.08, 0.09))
    static let card = adaptive(light: (1.00, 1.00, 0.99), dark: (0.11, 0.14, 0.15))
    static let accent = adaptive(light: (0.05, 0.42, 0.42), dark: (1.00, 0.76, 0.28))

    private static func adaptive(
        light: (Double, Double, Double), dark: (Double, Double, Double)
    ) -> Color {
        Color(UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// The Rivian-style version of a page of readings: a scene with the main value, then a card per section.
struct TrailReadingsPage: View {
    let groups: [ReadingGroup]
    let footer: (ReadingGroup) -> String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                TrailHero(kind: hero)
                SimulatorNote()
                if groups.contains(.speed) { TrailUnitPicker() }
                ForEach(groups.filter { $0 != .speed }) { card($0) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(TrailStyle.background)
    }

    private var hero: TrailHero.Kind {
        if groups.contains(.speed) { return .speed }
        return groups.contains(.fused) ? .tilt : .battery
    }

    private func card(_ group: ReadingGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(group.readings) { reading in
                    ReadingRow(reading: reading).padding(.vertical, 12)
                    if reading != group.readings.last { Divider() }
                }
            }
            .padding(.horizontal, 16)
            .background(TrailStyle.card, in: .rect(cornerRadius: 22))
            if let footer = footer(group) {
                Text(footer).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct TrailUnitPicker: View {
    @Environment(Sensors.self) private var sensors

    var body: some View {
        @Bindable var sensors = sensors
        Picker("Speed unit", selection: $sensors.speedUnit) {
            ForEach(SpeedUnit.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// The scene with one large value over it.
struct TrailHero: View {
    enum Kind { case speed, tilt, battery }

    let kind: Kind
    var height: CGFloat = 330
    @Environment(Sensors.self) private var sensors
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let content = self.content
        let isNight = colorScheme == .dark
        ZStack(alignment: .top) {
            TrailScene(
                distance: sensors.distanceTravelled,
                tilt: kind == .tilt ? sensors.motion.sideTilt ?? 0 : 0,
                isNight: isNight
            )
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(content.value)
                        .font(.system(size: height * 0.29, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(content.unit).font(.title3.weight(.medium))
                }
                Text(content.caption)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(isNight ? .white : Color(red: 0.08, green: 0.16, blue: 0.20))
            .padding(.top, height * 0.05)
            .padding(.horizontal, 16)
            .accessibilityElement(children: .combine)
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 28))
    }

    private var content: (value: String, unit: String, caption: String) {
        switch kind {
        case .speed:
            let speed = sensors.location.currentSpeed(at: sensors.now)
            return (
                format(speed.map(sensors.speedUnit.convert), decimals: 0),
                sensors.speedUnit.rawValue,
                speed == nil ? sensors.speedCaption : direction ?? sensors.speedCaption
            )
        case .tilt:
            return (format(sensors.motion.sideTilt, decimals: 0, unit: "°"), "", "Side tilt. The horizon stays level.")
        case .battery:
            let level = sensors.device.batteryLevel
            return (format(level, decimals: 0), level == nil ? "" : "%", "Battery: \(sensors.device.batteryState)")
        }
    }

    /// Such as "Heading NW, 317°".
    private var direction: String? {
        guard let course = sensors.location.location?.course.validReading else { return nil }
        return "Heading \(compassPoint(course)), \(format(course, decimals: 0, unit: "°"))"
    }
}

/// Mountains, trees, a road and a small truck. The scenery moves by the distance travelled.
private struct TrailScene: View {
    let distance: Double
    let tilt: Double
    let isNight: Bool

    private struct Palette {
        var skyTop, skyBottom, sun: Color
        var far, middle, near: (lit: Color, shade: Color)
        var tree, ground, road, line: Color
    }

    var body: some View {
        let palette = isNight ? Self.night : Self.day
        Canvas { context, size in
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: [palette.skyTop, palette.skyBottom]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.75)
                )
            )

            // Turn the world against the phone, and draw wide enough that no corner is left empty.
            context.translateBy(x: size.width / 2, y: size.height * 0.75)
            context.rotate(by: .degrees(-tilt))
            let reach = hypot(size.width, size.height)
            let unit = size.height / 330

            if isNight { drawStars(&context, reach: reach, unit: unit) }
            let sun = CGRect(x: 122 * unit, y: -218 * unit, width: 40 * unit, height: 40 * unit)
            context.fill(Path(ellipseIn: sun), with: .color(palette.sun))

            drawPeaks(&context, reach: reach, colors: palette.far, spacing: 120 * unit, height: 86 * unit,
                      base: 0, offset: distance * 0.4 * unit, seed: 1)
            drawPeaks(&context, reach: reach, colors: palette.middle, spacing: 92 * unit, height: 56 * unit,
                      base: 6 * unit, offset: distance * 1.2 * unit, seed: 2)
            drawPeaks(&context, reach: reach, colors: palette.near, spacing: 150 * unit, height: 34 * unit,
                      base: 18 * unit, offset: distance * 3 * unit, seed: 3)
            context.fill(
                Path(CGRect(x: -reach, y: 16 * unit, width: 2 * reach, height: reach)), with: .color(palette.ground)
            )
            drawTrees(&context, reach: reach, color: palette.tree, unit: unit)

            context.fill(
                Path(CGRect(x: -reach, y: 44 * unit, width: 2 * reach, height: 26 * unit)), with: .color(palette.road)
            )
            let dash = 34 * unit
            let shift = (distance * 14 * unit).truncatingRemainder(dividingBy: dash)
            for x in stride(from: -reach - shift, to: reach, by: dash) {
                context.fill(
                    Path(CGRect(x: x, y: 56 * unit, width: dash * 0.5, height: 2.5 * unit)), with: .color(palette.line)
                )
            }
            context.translateBy(x: 0, y: -8 * unit)
            drawTruck(&context, unit: unit)
        }
        .accessibilityHidden(true)
    }

    /// A repeatable number from 0 to 1 for each piece of scenery.
    private func random(_ index: Int, _ seed: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(seed) * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }

    private func drawPeaks(
        _ context: inout GraphicsContext, reach: Double, colors: (lit: Color, shade: Color),
        spacing: Double, height: Double, base: Double, offset: Double, seed: Int
    ) {
        let first = Int(((offset - reach) / spacing).rounded(.down)) - 1
        let last = Int(((offset + reach) / spacing).rounded(.up)) + 1
        for index in first...last {
            let x = Double(index) * spacing + (random(index, seed) - 0.5) * spacing * 0.5 - offset
            let top = base - height * (0.6 + 0.4 * random(index, seed + 10))
            let half = spacing * (0.75 + 0.25 * random(index, seed + 20))
            let ridge = half * 0.22

            var lit = Path()
            lit.addLines([CGPoint(x: x - half, y: base + 20), CGPoint(x: x, y: top), CGPoint(x: x + half, y: base + 20)])
            context.fill(lit, with: .color(colors.lit))
            // A hard-edged shadow side gives the drawn look.
            var shade = Path()
            shade.addLines([
                CGPoint(x: x, y: top),
                CGPoint(x: x - ridge * 0.4, y: top + (base - top) * 0.35),
                CGPoint(x: x + ridge * 0.6, y: top + (base - top) * 0.6),
                CGPoint(x: x - ridge * 0.2, y: base + 20),
                CGPoint(x: x + half, y: base + 20),
            ])
            context.fill(shade, with: .color(colors.shade))
        }
    }

    private func drawTrees(_ context: inout GraphicsContext, reach: Double, color: Color, unit: Double) {
        let spacing = 26 * unit
        let offset = distance * 7 * unit
        let first = Int(((offset - reach) / spacing).rounded(.down)) - 1
        let last = Int(((offset + reach) / spacing).rounded(.up)) + 1
        for index in first...last where random(index, 5) > 0.35 {
            let x = Double(index) * spacing + random(index, 6) * spacing * 0.6 - offset
            let height = (20 + 18 * random(index, 7)) * unit
            let base = 40 * unit
            for layer in 0..<3 {
                let top = base - height + Double(layer) * height * 0.24
                let half = height * (0.14 + 0.07 * Double(layer))
                var tree = Path()
                tree.addLines([
                    CGPoint(x: x - half, y: top + height * 0.42), CGPoint(x: x, y: top),
                    CGPoint(x: x + half, y: top + height * 0.42),
                ])
                context.fill(tree, with: .color(color))
            }
        }
    }

    private func drawStars(_ context: inout GraphicsContext, reach: Double, unit: Double) {
        for index in 0..<90 {
            let size = (1 + 1.4 * random(index, 32)) * unit
            let x = (random(index, 30) * 2 - 1) * reach
            let y = -random(index, 31) * reach
            context.fill(
                Path(ellipseIn: CGRect(x: x, y: y, width: size, height: size)), with: .color(.white.opacity(0.7))
            )
        }
    }

    private func drawTruck(_ context: inout GraphicsContext, unit: Double) {
        func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double = 0) -> Path {
            Path(
                roundedRect: CGRect(x: x * unit, y: y * unit, width: width * unit, height: height * unit),
                cornerRadius: radius * unit
            )
        }
        let body = Color(red: 0.93, green: 0.62, blue: 0.18)
        let dark = Color(red: 0.10, green: 0.13, blue: 0.15)

        context.fill(rect(-34, 66, 70, 4, 2), with: .color(.black.opacity(0.3)))
        // Driving to the right, because the scenery moves to the left.
        context.fill(rect(-10, 32, 30, 16, 5), with: .color(body))
        context.fill(rect(-6, 35, 10, 9, 2), with: .color(dark))
        context.fill(rect(6, 35, 11, 9, 2), with: .color(dark))
        context.fill(rect(-34, 44, 70, 16, 4), with: .color(body))
        context.fill(rect(-34, 54, 70, 6, 2), with: .color(Color(red: 0.74, green: 0.44, blue: 0.10)))
        context.fill(rect(33, 46, 3, 6, 1), with: .color(.white))
        context.fill(rect(-34, 46, 2, 6, 1), with: .color(.red))
        for x in [-26.0, 14.0] {
            context.fill(
                Path(ellipseIn: CGRect(x: x * unit, y: 53 * unit, width: 15 * unit, height: 15 * unit)),
                with: .color(dark)
            )
            context.fill(
                Path(ellipseIn: CGRect(x: (x + 4.5) * unit, y: 57.5 * unit, width: 6 * unit, height: 6 * unit)),
                with: .color(.gray)
            )
        }
    }

    private static let day = Palette(
        skyTop: Color(red: 0.52, green: 0.80, blue: 0.86), skyBottom: Color(red: 0.99, green: 0.90, blue: 0.72),
        sun: Color(red: 1.00, green: 0.97, blue: 0.86),
        far: (Color(red: 0.62, green: 0.73, blue: 0.80), Color(red: 0.49, green: 0.62, blue: 0.72)),
        middle: (Color(red: 0.86, green: 0.55, blue: 0.38), Color(red: 0.66, green: 0.37, blue: 0.31)),
        near: (Color(red: 0.42, green: 0.60, blue: 0.45), Color(red: 0.29, green: 0.47, blue: 0.38)),
        tree: Color(red: 0.13, green: 0.33, blue: 0.29), ground: Color(red: 0.72, green: 0.68, blue: 0.42),
        road: Color(red: 0.31, green: 0.33, blue: 0.36), line: Color(red: 0.98, green: 0.90, blue: 0.62)
    )

    private static let night = Palette(
        skyTop: Color(red: 0.04, green: 0.07, blue: 0.17), skyBottom: Color(red: 0.24, green: 0.24, blue: 0.42),
        sun: Color(red: 0.95, green: 0.94, blue: 0.84),
        far: (Color(red: 0.26, green: 0.30, blue: 0.47), Color(red: 0.19, green: 0.23, blue: 0.39)),
        middle: (Color(red: 0.25, green: 0.23, blue: 0.36), Color(red: 0.17, green: 0.16, blue: 0.28)),
        near: (Color(red: 0.12, green: 0.24, blue: 0.27), Color(red: 0.08, green: 0.18, blue: 0.21)),
        tree: Color(red: 0.03, green: 0.11, blue: 0.13), ground: Color(red: 0.13, green: 0.20, blue: 0.21),
        road: Color(red: 0.08, green: 0.10, blue: 0.12), line: Color(red: 0.72, green: 0.62, blue: 0.36)
    )
}
