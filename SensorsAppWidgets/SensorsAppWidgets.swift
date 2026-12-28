import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SensorsAppWidgets: WidgetBundle {
    var body: some Widget {
        ReadingsLiveActivity()
    }
}

/// The app's Live Activity on the lock screen and in the Dynamic Island.
struct ReadingsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReadingsActivity.self) { context in
            ReadingsActivityView(state: context.state, isStale: context.isStale)
        } dynamicIsland: { context in
            let main = context.state.main
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(main.title, systemImage: main.symbol)
                        .font(.subheadline)
                        .lineLimit(2)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LiveValue(item: main, size: 28)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        if !context.state.extras.isEmpty { LiveExtras(items: context.state.extras) }
                        if context.isStale { StaleNote() }
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.isStale ? "pause.circle" : main.symbol)
                    .accessibilityLabel(context.isStale ? "\(main.title), not updating" : main.title)
            } compactTrailing: {
                CompactValue(item: main)
            } minimal: {
                LiveText(item: main)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel(main.title)
            }
        }
    }
}

/// Next to the camera there is room for about eight characters.
private struct CompactValue: View {
    let item: LiveItem

    var body: some View {
        if item.clock == nil {
            Text(item.unit.isEmpty ? item.value : "\(item.value) \(item.unit)")
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: 76)
        } else {
            // A counting text takes all the width it can get.
            LiveText(item: item)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 58)
        }
    }
}
