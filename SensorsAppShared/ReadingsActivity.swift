import ActivityKit
import Foundation

/// What the app sends to its Live Activity. The app has already turned the readings into text.
struct ReadingsActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        /// Also shown in the Dynamic Island.
        var main: LiveItem
        /// Up to three.
        var extras: [LiveItem]
    }
}

/// One reading in a Live Activity.
struct LiveItem: Codable, Hashable, Sendable {
    /// A time that iOS keeps counting by itself, so it stays right between updates.
    enum Clock: Codable, Hashable, Sendable {
        case since(Date), until(Date)
    }

    /// Short enough for a third of the screen's width.
    var title: String
    /// The name of an SF symbol.
    var symbol: String
    var value: String
    var unit = ""
    /// Replaces the value.
    var clock: Clock?
}
