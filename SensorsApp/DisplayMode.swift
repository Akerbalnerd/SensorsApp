import SwiftUI

/// How the readings look. The measurements are the same in every mode.
enum DisplayMode: String, CaseIterable, Identifiable {
    case standard, lcars, tricorder, trail, terminal

    static let storageKey = "displayMode"

    var id: Self { self }

    var title: String {
        switch self {
        case .standard: "Standard"
        case .lcars: "LCARS"
        case .tricorder: "Tricorder"
        case .trail: "Rivian style"
        case .terminal: "Terminal"
        }
    }

    var explanation: String {
        switch self {
        case .standard: "Plain iPhone lists"
        case .lcars: "Star Trek computer panels"
        case .tricorder: "The handheld scanner from The Next Generation"
        case .trail: "An illustrated dashboard that moves as you do"
        case .terminal: "Every reading on one page, as plain text"
        }
    }

    var usesCondensedCapitals: Bool { self == .lcars || self == .tricorder }

    /// Dark whatever the system uses.
    var isAlwaysDark: Bool { usesCondensedCapitals || self == .terminal }

    /// Sets the dark looks to dark and lets the others follow the system.
    /// Set on the window, so that an open sheet changes too.
    @MainActor
    func applyInterfaceStyle() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = isAlwaysDark ? .dark : .unspecified
            }
        }
    }

    var tint: Color? {
        switch self {
        case .standard: nil
        case .lcars: LCARSStyle.orange
        case .tricorder: TricorderStyle.amber
        case .trail: TrailStyle.accent
        case .terminal: TerminalStyle.green
        }
    }

    var pageBackground: Color {
        switch self {
        case .standard: Color(.systemGroupedBackground)
        case .lcars, .terminal: .black
        case .tricorder: TricorderStyle.casing
        case .trail: TrailStyle.background
        }
    }

    var valueColor: Color {
        switch self {
        case .lcars: LCARSStyle.peach
        case .tricorder: TricorderStyle.glow
        case .terminal: TerminalStyle.green
        case .standard, .trail: .primary
        }
    }
}

extension EnvironmentValues {
    private struct DisplayModeKey: EnvironmentKey {
        static let defaultValue = DisplayMode.standard
    }

    var displayMode: DisplayMode {
        get { self[DisplayModeKey.self] }
        set { self[DisplayModeKey.self] = newValue }
    }
}

extension View {
    func condensedFont(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> some View {
        font(.system(style, weight: weight)).fontWidth(.condensed)
    }
}
