import SwiftUI

/// Tiles the user chooses and arranges. While editing, a tray below lists the readings to drag in.
struct CustomPageView: View {
    @Environment(CustomPage.self) private var page
    @Environment(\.isTricorder) private var isTricorder
    @State private var isEditing = false
    @State private var isTargeted = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isTricorder {
                    TricorderHeader(title: "My page").padding(.horizontal, 12)
                }
                tiles
                if isEditing {
                    Divider()
                    ReadingTray()
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.42 }
                        .transition(.move(edge: .bottom))
                }
            }
            .background(isTricorder ? .black : Color(.systemGroupedBackground))
            .navigationTitle(isTricorder ? "" : "My page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isEditing ? "Done" : "Edit") {
                        withAnimation { isEditing.toggle() }
                    }
                }
            }
        }
    }

    private var tiles: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SimulatorNote()
                if isTricorder, !isEditing { TricorderTrace() }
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
    @Environment(\.isTricorder) private var isTricorder
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            title
                .lineLimit(2)
                .padding(.trailing, isEditing ? 24 : 0)
            Spacer(minLength: 0)
            ReadingTileValue(value: reading.value(from: sensors))
            if let isOn = sensors.device.power(for: reading) {
                Toggle(reading.title, isOn: isOn).labelsHidden()
            }
        }
        .padding(14)
        .padding(.leading, isTricorder ? 6 : 0)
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
        if isTricorder {
            Text(reading.title.uppercased())
                .tricorderFont(.subheadline, weight: .bold)
                .foregroundStyle(TricorderStyle.color(for: reading.group))
        } else {
            Text(reading.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var background: some View {
        if isTricorder {
            // A colored edge on the left, like the blocks of the frame.
            HStack(spacing: 0) {
                TricorderStyle.color(for: reading.group).frame(width: 8)
                Color(white: 0.09)
            }
            .clipShape(.rect(cornerRadius: 18))
        } else {
            RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemGroupedBackground))
        }
    }
}

private struct ReadingTileValue: View {
    let value: ReadingValue
    @Environment(\.isTricorder) private var isTricorder

    var body: some View {
        if value.parts.count == 1 {
            Text(value.parts[0].text)
                .font(.system(.title, design: isTricorder ? .default : .rounded, weight: .semibold))
                .fontWidth(isTricorder ? .condensed : .standard)
                .foregroundStyle(isTricorder ? TricorderStyle.peach : .primary)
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
                            .fontWidth(isTricorder ? .condensed : .standard)
                            .foregroundStyle(isTricorder ? TricorderStyle.peach : .primary)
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
