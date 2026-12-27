import CoreBluetooth
import SwiftUI

struct BluetoothDevice: Identifiable, Equatable {
    var id: UUID
    var name: String?
    /// In dBm. Closer to zero is stronger.
    var signal: Double
    var lastSeen: Date
}

@MainActor
@Observable
final class BluetoothScanner: NSObject {
    private(set) var devices: [BluetoothDevice] = []
    private(set) var problem: String?
    @ObservationIgnored private var manager: CBCentralManager?
    @ObservationIgnored private var found: [UUID: BluetoothDevice] = [:]

    /// Scans until the task is cancelled.
    func run() async {
        problem = nil
        #if targetEnvironment(simulator)
        let samples: [(String?, Double)] = [("Headphones", -48), ("Watch", -55), (nil, -67), ("TV", -74), (nil, -88)]
        let ids = samples.map { _ in UUID() }
        while !Task.isCancelled {
            for (id, sample) in zip(ids, samples) { add(id, name: sample.0, signal: sample.1 + Double.random(in: -2...2)) }
            show()
            try? await Task.sleep(for: .seconds(1))
        }
        #else
        // Making the manager asks for permission the first time.
        manager = CBCentralManager(delegate: self, queue: nil)
        while !Task.isCancelled {
            show()
            try? await Task.sleep(for: .seconds(1))
        }
        #endif
    }

    func stop() {
        if manager?.state == .poweredOn { manager?.stopScan() }
        manager = nil
        found = [:]
        devices = []
    }

    private func add(_ id: UUID, name: String?, signal: Double) {
        // Single readings jump around, so ease toward new ones.
        let old = found[id]
        found[id] = BluetoothDevice(
            id: id, name: name ?? old?.name, signal: old.map { $0.signal + (signal - $0.signal) * 0.3 } ?? signal, lastSeen: .now)
    }

    /// Once a second, so that the list stays readable.
    private func show() {
        found = found.filter { $0.value.lastSeen.timeIntervalSinceNow > -15 }
        devices = found.values.sorted { $0.signal > $1.signal }
    }
}

extension BluetoothScanner: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            problem = nil
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .poweredOff: problem = "Bluetooth is off."
        case .unauthorized: problem = "Bluetooth access is off for this app in Settings."
        case .unsupported: problem = "This iPhone can't scan for Bluetooth devices."
        default: break
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber
    ) {
        // 127 means that the signal could not be read.
        guard rssi.intValue < 20 else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        add(peripheral.identifier, name: name, signal: rssi.doubleValue)
    }
}

struct BluetoothView: View {
    @State private var scanner = BluetoothScanner()

    var body: some View {
        List {
            Section {
                if let problem = scanner.problem {
                    ProblemLabel(problem)
                } else if scanner.devices.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking for devices").foregroundStyle(.secondary)
                    }
                }
                ForEach(scanner.devices) { row($0) }
                SampleNote()
            } header: {
                Text(scanner.devices.isEmpty ? "Nearby" : "\(scanner.devices.count) nearby, strongest first")
            } footer: {
                Text("Many devices hide their name. Walls and bodies weaken the signal, so it only hints at the distance.")
            }
        }
        .monospacedDigit()
        .toolStyle(title: "Bluetooth scanner")
        .whileVisible { await scanner.run() } stop: { scanner.stop() }
    }

    private func row(_ device: BluetoothDevice) -> some View {
        HStack {
            // From -100, barely there, to -40, right next to the iPhone.
            Image(systemName: "cellularbars", variableValue: min(1, max(0.05, (device.signal + 100) / 60)))
                .foregroundStyle(.tint)
            Text(device.name ?? "Unnamed device").foregroundStyle(device.name == nil ? .secondary : .primary)
            Spacer()
            Text(format(device.signal, decimals: 0, unit: "dBm")).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
