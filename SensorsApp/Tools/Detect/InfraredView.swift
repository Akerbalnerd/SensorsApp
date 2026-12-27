import SwiftUI

@MainActor
@Observable
final class InfraredSpotter {
    private(set) var problem: String?
    @ObservationIgnored private(set) lazy var camera = ToolCamera()
    @ObservationIgnored private var isWanted = false

    func start(front: Bool, dark: Bool) async {
        problem = nil
        isWanted = true
        #if !targetEnvironment(simulator)
        do {
            _ = try await camera.start(front ? .frontPicture : .aim) { _ in }
            // The page may have closed while the camera started.
            if isWanted { darken(dark) } else { camera.stop() }
        } catch {
            problem = (error as? CameraProblem)?.message ?? error.localizedDescription
        }
        #endif
    }

    func darken(_ isDark: Bool) {
        #if !targetEnvironment(simulator)
        camera.setBrightness(stops: isDark ? -3 : 0)
        #endif
    }

    func stop() {
        isWanted = false
        #if !targetEnvironment(simulator)
        camera.stop()
        #endif
    }
}

/// A plain camera picture, because the camera sees a little of the infrared light that eyes don't.
struct InfraredView: View {
    @State private var spotter = InfraredSpotter()
    @State private var usesFront = true
    @State private var isDark = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                Picker("Camera", selection: $usesFront) {
                    Text("Front camera").tag(true)
                    Text("Back camera").tag(false)
                }
                .pickerStyle(.segmented)
                picture
                    .frame(height: 340)
                    .clipShape(.rect(cornerRadius: 14))
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                Toggle("Darker picture", isOn: $isDark)
                if let problem = spotter.problem { ProblemLabel(problem) }
            } footer: {
                Text("Point a TV remote at the camera, a hand's width away, and hold down a button. A flickering white or purple light at its tip is infrared, if you can't see it with your own eyes. A darker picture makes it easier to spot in a bright room.\n\nMost iPhone cameras filter infrared out, so try both cameras. Some remotes use Bluetooth and give no light. This doesn't show heat.")
            }
        }
        .toolStyle(title: "Infrared spotter")
        // Restarts when the camera changes, and stops in the background.
        .task(id: "\(usesFront) \(scenePhase == .background)") {
            if scenePhase == .background { spotter.stop() } else { await spotter.start(front: usesFront, dark: isDark) }
        }
        .onDisappear { spotter.stop() }
        .onChange(of: isDark) { spotter.darken(isDark) }
    }

    @ViewBuilder private var picture: some View {
        #if targetEnvironment(simulator)
        Color.black.overlay { Text("The simulator has no camera.").font(.footnote).foregroundStyle(.white) }
        #else
        CameraPreview(layer: spotter.camera.previewLayer).background(.black)
        #endif
    }
}
