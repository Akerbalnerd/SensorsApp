import SwiftUI

struct ContentView: View {
    @State private var sensors = Sensors()
    @State private var customPage = CustomPage()
    @State private var recorder = Recorder()
    @State private var drive = DriveSession()
    @State private var flight = FlightSession()
    @State private var live = LiveReadings()
    @AppStorage(DisplayMode.storageKey) private var displayMode = DisplayMode.standard
    @State private var tab = Tab.page
    @State private var isShowingSettings = false
    @Environment(\.scenePhase) private var scenePhase

    private enum Tab { case page, location, motion, phone, tools }

    var body: some View {
        TabView(selection: $tab) {
            if displayMode == .terminal {
                TerminalPage(isShowingSettings: $isShowingSettings)
                    .tabItem { Label("Terminal", systemImage: "terminal") }
                    .tag(Tab.page)
            } else {
                CustomPageView(isShowingSettings: $isShowingSettings)
                    .tabItem { Label("My page", systemImage: "square.grid.2x2") }
                    .tag(Tab.page)
                ReadingsPage(
                    title: "Location", groups: [.speed, .position, .compass], isShowingSettings: $isShowingSettings)
                    .tabItem { Label("Location", systemImage: "location") }
                    .tag(Tab.location)
                ReadingsPage(title: "Motion", groups: [.fused, .raw], isShowingSettings: $isShowingSettings)
                    .tabItem { Label("Motion", systemImage: "gyroscope") }
                    .tag(Tab.motion)
                ReadingsPage(
                    title: "Phone", groups: [.barometer, .steps, .device], isShowingSettings: $isShowingSettings)
                    .tabItem { Label("Phone", systemImage: "iphone") }
                    .tag(Tab.phone)
            }
            ToolsPage()
                .tabItem { Label("Tools", systemImage: "wrench.and.screwdriver") }
                .tag(Tab.tools)
        }
        // Outside the tabs, so that choosing a mode doesn't close the sheet with the page it was opened from.
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
        .environment(sensors)
        .environment(customPage)
        .environment(recorder)
        .environment(drive)
        .environment(flight)
        .environment(live)
        .environment(\.displayMode, displayMode)
        .tint(displayMode.tint)
        .onChange(of: displayMode, initial: true) {
            displayMode.applyInterfaceStyle()
            // The terminal has everything on one page.
            if displayMode == .terminal, tab != .tools { tab = .page }
        }
        .task {
            await sensors.run {
                recorder.refresh(from: sensors)
                drive.refresh(from: sensors)
                flight.refresh(from: sensors)
                live.refresh(from: sensors, flight: flight)
            }
        }
        // The destination and the airports belong to the Flight page, but the Live Activity may show them.
        .task(id: live.isOn && live.needsDestination) {
            if live.isOn, live.needsDestination { await flight.loadAirports() }
        }
        .onChange(of: scenePhase, initial: true) {
            live.isInFront = scenePhase == .active
            sensors.isInBackground = scenePhase == .background
            if scenePhase == .background { sensors.device.stopMicrophone() }
        }
    }
}

#Preview {
    ContentView()
}
