import SwiftUI

/// How the readings look. The measurements are the same in every mode.
enum DisplayMode: String, CaseIterable, Identifiable {
    case standard, lcars, tricorder, trail

    static let storageKey = "displayMode"

    var id: Self { self }

    var title: String {
        switch self {
        case .standard: "Standard"
        case .lcars: "LCARS"
        case .tricorder: "Tricorder"
        case .trail: "Rivian style"
        }
    }

    var explanation: String {
        switch self {
        case .standard: "Plain iPhone lists"
        case .lcars: "Star Trek computer panels"
        case .tricorder: "The handheld scanner from The Next Generation"
        case .trail: "An illustrated dashboard that moves as you do"
        }
    }

    var usesCondensedCapitals: Bool { self == .lcars || self == .tricorder }

    /// Sets the dark looks to dark and lets the others follow the system.
    /// SwiftUI's preferredColorScheme stops following the system once it has forced a scheme.
    @MainActor
    func applyInterfaceStyle() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = usesCondensedCapitals ? .dark : .unspecified
            }
        }
    }

    var tint: Color? {
        switch self {
        case .standard: nil
        case .lcars: LCARSStyle.orange
        case .tricorder: TricorderStyle.amber
        case .trail: TrailStyle.accent
        }
    }

    var pageBackground: Color {
        switch self {
        case .standard: Color(.systemGroupedBackground)
        case .lcars: .black
        case .tricorder: TricorderStyle.casing
        case .trail: TrailStyle.background
        }
    }

    var valueColor: Color {
        switch self {
        case .lcars: LCARSStyle.peach
        case .tricorder: TricorderStyle.glow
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
