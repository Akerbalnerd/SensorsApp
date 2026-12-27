import Foundation
import Network

/// Finds another iPhone with this page open and swaps one message with it.
///
/// Both advertise and both look. Each has a random name for as long as the page is open, and the one whose name sorts
/// first makes the connection, so there is only one.
@MainActor
final class PeerLink {
    private static let service = "_sensorsapp._tcp"
    /// Larger than any token, and small enough to refuse nonsense from a stranger.
    private static let longestMessage = 10_000

    private let name = UUID().uuidString
    private let message: Data
    private let onMessage: (Data) -> Void
    private let onLost: () -> Void
    private let onProblem: (String) -> Void
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connection: NWConnection?

    /// `onMessage` gets what the other iPhone sent.
    init(
        message: Data, onMessage: @escaping (Data) -> Void, onLost: @escaping () -> Void, onProblem: @escaping (String) -> Void
    ) {
        (self.message, self.onMessage, self.onLost, self.onProblem) = (message, onMessage, onLost, onProblem)
    }

    // Everything runs on the main queue, which is the main actor's.
    func start() {
        do {
            let listener = try NWListener(using: Self.parameters)
            listener.service = NWListener.Service(name: name, type: Self.service)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.use(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    if case .failed = state { self?.onProblem("The other iPhone can't find this one. Check that Wi-Fi is on.") }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            onProblem("Looking for the other iPhone could not be started.")
            return
        }
        let browser = NWBrowser(for: .bonjour(type: Self.service, domain: nil), using: Self.parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.connect(to: results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .waiting, .failed:
                    self?.onProblem("Allow Local Network for this app in Settings, and check that Wi-Fi is on.")
                default: break
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        listener?.cancel()
        browser?.cancel()
        connection?.cancel()
        (listener, browser, connection) = (nil, nil, nil)
    }

    private static var parameters: NWParameters {
        let options = NWProtocolTCP.Options()
        // Notices within seconds when the other iPhone is gone.
        options.enableKeepalive = true
        options.keepaliveIdle = 2
        options.keepaliveInterval = 2
        options.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: options)
        // Works without a shared Wi-Fi network.
        parameters.includePeerToPeer = true
        return parameters
    }

    private func connect(to results: Set<NWBrowser.Result>) {
        guard connection == nil else { return }
        for result in results {
            guard case .service(let other, _, _, _) = result.endpoint, other != name, name < other else { continue }
            use(NWConnection(to: result.endpoint, using: Self.parameters))
            return
        }
    }

    private func use(_ new: NWConnection) {
        // One other iPhone at a time.
        guard connection == nil else { new.cancel(); return }
        connection = new
        new.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready: self?.swapMessages(over: new)
                case .failed, .cancelled, .waiting: self?.drop(new)
                default: break
                }
            }
        }
        new.start(queue: .main)
    }

    private func drop(_ old: NWConnection) {
        guard connection === old else { return }
        connection = nil
        old.cancel()
        onLost()
        // Try again if the other iPhone is still there.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if let results = browser?.browseResults { connect(to: results) }
        }
    }

    /// The message's length in two bytes, then the message.
    private func swapMessages(over connection: NWConnection) {
        var packet = Data([UInt8(message.count >> 8), UInt8(message.count & 255)])
        packet.append(message)
        connection.send(content: packet, completion: .contentProcessed { _ in })
        connection.receive(minimumIncompleteLength: 2, maximumLength: 2) { [weak self] data, _, _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let data, data.count == 2 else { self.drop(connection); return }
                let length = Int(data[data.startIndex]) * 256 + Int(data[data.startIndex + 1])
                guard length > 0, length <= Self.longestMessage else { self.drop(connection); return }
                self.receive(length, over: connection)
            }
        }
    }

    private func receive(_ length: Int, over connection: NWConnection) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let data, data.count == length else { self.drop(connection); return }
                self.onMessage(data)
                self.watchForEnd(of: connection)
            }
        }
    }

    /// Nothing more is sent, so the next thing to arrive is the end.
    private func watchForEnd(of connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in
            MainActor.assumeIsolated { self?.drop(connection) }
        }
    }
}
