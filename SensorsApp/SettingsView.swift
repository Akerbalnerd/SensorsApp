import SwiftUI

struct SettingsButton: View {
    @State private var isShowingSettings = false

    var body: some View {
        Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
    }
}

private struct SettingsView: View {
    @AppStorage(DisplayMode.storageKey) private var displayMode = DisplayMode.standard
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker("Display mode", selection: $displayMode) {
                    ForEach(DisplayMode.allCases) { mode in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.title)
                            Text(mode.explanation)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("mode-\(mode.rawValue)")
                        .tag(mode)
                    }
                }
                .pickerStyle(.inline)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(displayMode.colorScheme)
    }
}
