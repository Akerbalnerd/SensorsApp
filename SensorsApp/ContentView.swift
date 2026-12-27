import SwiftUI

struct ContentView: View {
    @State private var sensors = Sensors()
    @State private var customPage = CustomPage()
    @State private var recorder = Recorder()
    @State private var drive = DriveSession()
    @AppStorage(DisplayMode.storageKey) private var displayMode = DisplayMode.standard
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            CustomPageView()
                .tabItem { Label("My page", systemImage: "square.grid.2x2") }
            ReadingsPage(title: "Location", groups: [.speed, .position, .compass])
                .tabItem { Label("Location", systemImage: "location") }
            ReadingsPage(title: "Motion", groups: [.fused, .raw])
                .tabItem { Label("Motion", systemImage: "gyroscope") }
            ReadingsPage(title: "Phone", groups: [.barometer, .steps, .device])
                .tabItem { Label("Phone", systemImage: "iphone") }
            ToolsPage()
                .tabItem { Label("Tools", systemImage: "wrench.and.screwdriver") }
        }
        .environment(sensors)
        .environment(customPage)
        .environment(recorder)
        .environment(drive)
        .environment(\.displayMode, displayMode)
        .tint(displayMode.tint)
        .onChange(of: displayMode, initial: true) { displayMode.applyInterfaceStyle() }
        .task {
            await sensors.run {
                recorder.refresh(from: sensors)
                drive.refresh(from: sensors)
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { sensors.device.stopMicrophone() }
        }
    }
}

#Preview {
    ContentView()
}
