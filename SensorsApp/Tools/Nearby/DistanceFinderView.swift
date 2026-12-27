import NearbyInteraction
import SwiftUI

/// Measures the distance to another iPhone by timing ultra-wideband radio signals between them.
@MainActor
@Observable
final class DistanceFinder: NSObject {
    enum State: Equatable {
        case searching
        case connected
        case measuring
    }

    private(set) var state = State.searching
    /// In meters.
    private(set) var distance: Double?
    private(set) var problem: String?
    @ObservationIgnored private var session: NISession?
    @ObservationIgnored private var link: PeerLink?
    @ObservationIgnored private var configuration: NINearbyPeerConfiguration?

    func start() {
        stop()
        #if targetEnvironment(simulator)
        (state, distance) = (.measuring, 3.27)
        #else
        guard NISession.deviceCapabilities.supportsPreciseDistanceMeasurement else {
            problem = "This iPhone has no ultra-wideband chip."
            return
        }
        problem = nil
        connect()
        #endif
    }

    func stop() {
        link?.stop()
        session?.invalidate()
        (link, session, configuration, distance) = (nil, nil, nil, nil)
        state = .searching
    }

    /// A session works with one other iPhone and can't be used again, so each connection starts from a new one.
    private func connect() {
        let session = NISession()
        session.delegate = self
        self.session = session
        guard let token = session.discoveryToken,
              let message = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) else {
            problem = "Distance measuring could not be started."
            return
        }
        let link = PeerLink(message: message) { [weak self] data in
            self?.measure(with: data)
        } onLost: { [weak self] in
            self?.restart()
        } onProblem: { [weak self] problem in
            self?.problem = problem
        }
        self.link = link
        link.start()
    }

    private func measure(with data: Data) {
        guard let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self, from: data) else { return }
        problem = nil
        let configuration = NINearbyPeerConfiguration(peerToken: token)
        self.configuration = configuration
        state = .connected
        session?.run(configuration)
    }

    private func restart() {
        guard session != nil else { return }
        stop()
        Task {
            // Lets the other iPhone notice too.
            try? await Task.sleep(for: .seconds(1))
            if session == nil, isWanted { connect() }
        }
    }

    /// Whether the page is still open.
    @ObservationIgnored var isWanted = false
}

extension DistanceFinder: @preconcurrency NISessionDelegate {
    func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        guard session === self.session, let meters = nearbyObjects.first?.distance else { return }
        distance = Double(meters)
        state = .measuring
    }

    func session(_ session: NISession, didRemove nearbyObjects: [NINearbyObject], reason: NINearbyObject.RemovalReason) {
        guard session === self.session else { return }
        distance = nil
        state = .connected
        // Out of range or behind something. Keep trying while the other iPhone is still connected.
        if reason == .timeout, let configuration { session.run(configuration) }
    }

    func sessionSuspensionEnded(_ session: NISession) {
        if session === self.session, let configuration { session.run(configuration) }
    }

    func session(_ session: NISession, didInvalidateWith error: any Error) {
        guard session === self.session else { return }
        if (error as? NIError)?.code == .userDidNotAllow {
            stop()
            problem = "Nearby Interactions access is off for this app in Settings."
        } else {
            restart()
        }
    }
}

struct DistanceFinderView: View {
    @State private var finder = DistanceFinder()

    var body: some View {
        List {
            Section {
                BigReading(value: finder.distance.map(RangeEstimate.describe) ?? noReading, caption: caption)
                if let problem = finder.problem { ProblemLabel(problem) }
                SampleNote()
            } footer: {
                Text("Open this page on two iPhones that both have this app. It needs an iPhone 11 or later with an ultra-wideband chip, which the iPhone SE and 16e don't have. Turn on Wi-Fi and Bluetooth, and point the backs toward each other. It is good to about 10 cm, up to several meters, and walls and bodies block it.")
            }
        }
        .monospacedDigit()
        .toolStyle(title: "Distance to iPhone")
        .whileVisible {
            finder.isWanted = true
            finder.start()
        } stop: {
            finder.isWanted = false
            finder.stop()
        }
    }

    private var caption: String {
        switch finder.state {
        case .searching: finder.problem == nil ? "Looking for the other iPhone" : "Not connected"
        case .connected: "Connected. Point the iPhones at each other."
        case .measuring: "Between the two iPhones"
        }
    }
}
