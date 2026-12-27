import SwiftUI

/// Tiles the user chooses and arranges. While editing, a tray below lists the readings to drag in.
struct CustomPageView: View {
    @Environment(CustomPage.self) private var page
    @Environment(\.displayMode) private var displayMode
    @State private var isShowingSettings = false
    @State private var isEditing = false
    @State private var library = TricorderLibrary.readings
    @State private var isTargeted = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if displayMode == .lcars {
                    LCARSHeader(title: "My page").padding(.horizontal, 12)
                }
                if displayMode == .tricorder {
                    device
                } else {
                    tiles
                }
                if isEditing {
                    Divider()
                    ReadingTray()
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.42 }
                        .transition(.move(edge: .bottom))
                }
            }
            .background(displayMode == .tricorder ? .black : displayMode.pageBackground)
            .navigationTitle(displayMode == .lcars ? "" : "My page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isEditing ? "Done" : "Edit") {
                        withAnimation { isEditing.toggle() }
                    }
                }
            }
        }
        .needsSensors(SensorNeeds(page.readings).union(displayMode.needs))
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
    }

    private var device: some View {
        TricorderCasing {
            // Editing needs the tiles, whichever screen was showing.
            if library == .plot, !isEditing {
                TricorderPlotScreen()
            } else {
                tiles
            }
        } controls: {
            if !isEditing {
                TricorderKeys(title: "LIBRARY", keys: TricorderLibrary.keys, selection: $library)
            }
        }
    }

    private var tiles: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SimulatorNote()
                if !isEditing {
                    if displayMode == .lcars { AccelerationPlot(colors: LCARSStyle.rowColors) }
                    if displayMode == .trail { TrailHero(kind: .speed, height: 230) }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(page.readings) { ReadingTile(reading: $0, isEditing: isEditing) }
                }
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if page.readings.isEmpty {
                ContentUnavailableView(
                    "Nothing here yet",
                    systemImage: "square.grid.2x2",
                    description: Text(isEditing
                        ? "Drag a measurement up here, or tap it."
                        : "Tap Edit to choose measurements.")
                )
                .allowsHitTesting(false)
            }
        }
        .background(isTargeted ? Color.accentColor.opacity(0.12) : .clear)
        .contentShape(.rect)
        // A drop between or below the tiles goes to the end.
        .dropDestination(for: String.self) { items, _ in
            guard let reading = items.first.flatMap(Reading.init) else { return false }
            withAnimation { page.place(reading) }
            return true
        } isTargeted: { isTargeted = $0 }
    }
}

private struct ReadingTile: View {
    let reading: Reading
    let isEditing: Bool
    @Environment(CustomPage.self) private var page
    @Environment(Sensors.self) private var sensors
    @Environment(\.displayMode) private var displayMode
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            title
                .lineLimit(3)
                .padding(.trailing, isEditing ? 24 : 0)
            Spacer(minLength: 0)
            ReadingTileValue(value: reading.value(from: sensors))
            if let isOn = sensors.device.power(for: reading) {
                Toggle(reading.title, isOn: isOn).labelsHidden()
            }
        }
        .padding(14)
        .padding(.leading, displayMode == .lcars ? 6 : 0)
        .frame(maxWidth: .infinity, minHeight: 124, maxHeight: .infinity, alignment: .leading)
        .background { background }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor, lineWidth: 3)
            }
        }
        .contentShape(.dragPreview, .rect(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tile-\(reading.rawValue)")
        .draggable(reading.rawValue)
        .dropDestination(for: String.self) { items, _ in
            guard let dropped = items.first.flatMap(Reading.init) else { return false }
            withAnimation { page.place(dropped, at: reading) }
            return true
        } isTargeted: { isTargeted = $0 }
        .overlay(alignment: .topTrailing) {
            if isEditing {
                Button("Remove \(reading.title)", systemImage: "minus.circle.fill") {
                    withAnimation { page.remove(reading) }
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .frame(width: 44, height: 44)
            }
        }
    }

    @ViewBuilder private var title: some View {
        if displayMode.usesCondensedCapitals {
            Text(reading.title.uppercased())
                .condensedFont(.subheadline, weight: .bold)
                .foregroundStyle(
                    displayMode == .lcars ? LCARSStyle.color(for: reading.group) : TricorderStyle.amber
                )
        } else {
            Text(reading.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        switch displayMode {
        case .standard:
            shape.fill(Color(.secondarySystemGroupedBackground))
        case .lcars:
            // A colored edge on the left, like the blocks of the frame.
            HStack(spacing: 0) {
                LCARSStyle.color(for: reading.group).frame(width: 8)
                Color(white: 0.09)
            }
            .clipShape(shape)
        case .tricorder:
            shape.strokeBorder(TricorderStyle.glow.opacity(0.35), lineWidth: 1.5)
        case .trail:
            shape.fill(TrailStyle.card)
        }
    }
}

private struct ReadingTileValue: View {
    let value: ReadingValue
    @Environment(\.displayMode) private var displayMode

    var body: some View {
        if value.parts.count == 1 {
            Text(value.parts[0].text)
                .font(.system(.title, design: displayMode == .standard ? .rounded : .default, weight: .semibold))
                .fontWidth(displayMode.usesCondensedCapitals ? .condensed : .standard)
                .foregroundStyle(displayMode.valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.4)
        } else {
            VStack(spacing: 2) {
                ForEach(value.parts, id: \.label) { part in
                    HStack(alignment: .firstTextBaseline) {
                        Text(part.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(value.unit.isEmpty ? part.text : "\(part.text) \(value.unit)")
                            .monospacedDigit()
                            .fontWidth(displayMode.usesCondensedCapitals ? .condensed : .standard)
                            .foregroundStyle(displayMode.valueColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
            }
        }
    }
}

/// The readings that are not on the page yet. Dropping a tile here takes it off the page.
private struct ReadingTray: View {
    @Environment(CustomPage.self) private var page

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text("Drag a measurement onto the page, or tap it to add it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ForEach(ReadingGroup.allCases) { group in
                    let available = group.readings.filter { !page.contains($0) }
                    if !available.isEmpty {
                        Text(group.title)
                            .font(.headline)
                            .padding(.top, 8)
                        ForEach(available) { chip($0) }
                    }
                }
            }
            .padding()
        }
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
        .dropDestination(for: String.self) { items, _ in
            guard let reading = items.first.flatMap(Reading.init) else { return false }
            withAnimation { page.remove(reading) }
            return true
        }
    }

    private func chip(_ reading: Reading) -> some View {
        HStack {
            Text(reading.title)
            Spacer()
            Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        .contentShape(.dragPreview, .rect(cornerRadius: 12))
        .onTapGesture { withAnimation { page.place(reading) } }
        .draggable(reading.rawValue)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("tray-\(reading.rawValue)")
    }
}
