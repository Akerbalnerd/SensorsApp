import SwiftUI

/// The Live Activity on the lock screen. The app shows it as a preview too.
struct ReadingsActivityView: View {
    let state: ReadingsActivity.ContentState
    var isStale = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(state.main.title, systemImage: state.main.symbol)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 12)
                LiveValue(item: state.main, size: 38)
            }
            .accessibilityElement(children: .combine)
            if !state.extras.isEmpty { LiveExtras(items: state.extras) }
            if isStale { StaleNote() }
        }
        .padding(16)
    }
}

/// The smaller readings, next to each other.
struct LiveExtras: View {
    let items: [LiveItem]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LiveValue(item: item, size: 19, alignment: .leading)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct LiveValue: View {
    let item: LiveItem
    let size: CGFloat
    var alignment = TextAlignment.trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            LiveText(item: item)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .multilineTextAlignment(alignment)
            if !item.unit.isEmpty, item.clock == nil {
                Text(item.unit)
                    .font(.system(size: max(12, size * 0.45), weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }
}

/// The value without its unit.
struct LiveText: View {
    let item: LiveItem

    var body: some View {
        Group {
            switch item.clock {
            case .since(let start): Text(timerInterval: start...Date.distantFuture, countsDown: false)
            case .until(let end): Text(timerInterval: min(.now, end)...end, countsDown: true)
            case nil: Text(item.value)
            }
        }
        .monospacedDigit()
    }
}

/// iOS shows this when the app hasn't sent anything for a while.
struct StaleNote: View {
    var body: some View {
        Label("Not updating. Open Sensors to continue.", systemImage: "pause.circle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
