import AVFoundation
import Observation
import UIKit

@MainActor
@Observable
final class DeviceSensors {
    private(set) var batteryLevel: Double?
    private(set) var batteryState = noReading
    private(set) var thermalState = noReading
    private(set) var orientation = noReading
    private(set) var brightness: Double?

    private(set) var isNear = false
    private(set) var timesCovered = 0
    private(set) var isProximityOn = false

    private(set) var soundLevel: Double?
    private(set) var isMicrophoneOn = false
    private(set) var microphoneProblem: String?

    private var recorder: AVAudioRecorder?

    func start() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        // Readings are no use on a locked phone, so keep the screen awake.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func refresh() {
        // Assigning a value redraws whatever shows it, even if it is the same.
        func update<Value: Equatable>(_ property: ReferenceWritableKeyPath<DeviceSensors, Value>, _ value: Value) {
            if self[keyPath: property] != value { self[keyPath: property] = value }
        }
        let device = UIDevice.current
        update(\.batteryLevel, Double(device.batteryLevel).validReading.map { $0 * 100 })
        let batteryState = switch device.batteryState {
        case .charging: "Charging"
        case .full: "Full"
        case .unplugged: "On battery"
        default: noReading
        }
        update(\.batteryState, batteryState)
        let thermalState = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Hot"
        case .critical: "Too hot"
        @unknown default: noReading
        }
        update(\.thermalState, thermalState)
        let orientation = switch device.orientation {
        case .portrait: "Upright"
        case .portraitUpsideDown: "Upside down"
        case .landscapeLeft: "Landscape, top to the left"
        case .landscapeRight: "Landscape, top to the right"
        case .faceUp: "Face up"
        case .faceDown: "Face down"
        default: noReading
        }
        update(\.orientation, orientation)
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        update(\.brightness, scene.map { $0.screen.brightness * 100 })

        let near = device.proximityState
        if near, !isNear { timesCovered += 1 }
        update(\.isNear, near)

        recorder?.updateMeters()
        update(\.soundLevel, recorder.map { Double($0.averagePower(forChannel: 0)) })
    }

    /// Off by default because iOS blanks the screen while the sensor is covered.
    func setProximity(on: Bool) {
        UIDevice.current.isProximityMonitoringEnabled = on
        isProximityOn = UIDevice.current.isProximityMonitoringEnabled
        timesCovered = 0
    }

    func setMicrophone(on: Bool) async {
        microphoneProblem = nil
        guard on else { return stopMicrophone() }
        guard await AVAudioApplication.requestRecordPermission() else {
            microphoneProblem = "Microphone access is off for this app in Settings."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: .mixWithOthers)
            try session.setActive(true)
            // Only the level is needed, so the audio itself is thrown away.
            let recorder = try AVAudioRecorder(
                url: URL(fileURLWithPath: "/dev/null"),
                settings: [
                    AVFormatIDKey: kAudioFormatAppleLossless,
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1,
                ]
            )
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw CocoaError(.featureUnsupported) }
            self.recorder = recorder
            isMicrophoneOn = true
        } catch {
            stopMicrophone()
            microphoneProblem = "The microphone could not be started."
        }
    }

    func stopMicrophone() {
        guard isMicrophoneOn || recorder != nil else { return }
        recorder?.stop()
        recorder = nil
        isMicrophoneOn = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
