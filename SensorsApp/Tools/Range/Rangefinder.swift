import AVFoundation
import Observation

enum RangeMethod: String, CaseIterable, Identifiable {
    case lidar, stereo, size, tilt

    var id: Self { self }

    var title: String {
        switch self {
        case .lidar: "LiDAR"
        case .stereo: "Two lenses"
        case .size: "Size"
        case .tilt: "Tilt"
        }
    }

    var advice: String {
        switch self {
        case .lidar:
            "The most accurate, up to about 5 m. Black, shiny and see-through surfaces return little light."
        case .stereo:
            "Compares two back lenses, like your eyes do. The error grows with the square of the distance, because the lenses are so close together. It needs detail in the small square, and light."
        case .size:
            "For things of known height, at any distance. Put the lines at the top and bottom. The result is only as good as the height you enter."
        case .tilt:
            "Aim at the spot where something touches the ground. It works on level ground, up to about 30 times the height you hold the iPhone at."
        }
    }
}

/// Runs the camera for the chosen method and turns what it delivers into a distance.
@MainActor
@Observable
final class Rangefinder {
    private(set) var method = RangeMethod.lidar
    /// From the LiDAR or the two lenses. The other methods are worked out from the aim.
    private(set) var measured: RangeEstimate?
    private(set) var note: String?
    private(set) var problem: String?
    private(set) var previewLayer: AVCaptureVideoPreviewLayer?
    private(set) var fieldOfView = 0.0
    /// Millimeters between the two lenses, from the iPhone's own calibration.
    private(set) var lensSpacing: Double?
    private(set) var isCalibrated = false
    /// The last LiDAR distance that is good for matching the two lenses.
    private(set) var lidarReference: Double?

    let lensPair = StereoCamera.Pair.available
    @ObservationIgnored private lazy var camera = ToolCamera()
    @ObservationIgnored private var stereoCamera: StereoCamera?
    @ObservationIgnored private var recent: [StereoReading] = []
    @ObservationIgnored private var failures = 0
    /// Changes with every start and stop, so that late results of an earlier method are ignored.
    @ObservationIgnored private var generation = 0

    static let historyLength = 12

    func start(_ method: RangeMethod) async {
        stop()
        self.method = method
        generation += 1
        let generation = generation
        #if targetEnvironment(simulator)
        showSample(method)
        #else
        do {
            if method == .stereo {
                try await startStereo(generation)
            } else {
                let fieldOfView = try await camera.start(method == .lidar ? .lidar : .aim) { [weak self] sample in
                    guard case .depth(let depth) = sample else { return }
                    Task { @MainActor in self?.show(depth, generation) }
                }
                guard generation == self.generation else { return }
                self.fieldOfView = fieldOfView
                previewLayer = camera.previewLayer
            }
        } catch {
            guard generation == self.generation else { return }
            problem = (error as? CameraProblem)?.message ?? error.localizedDescription
        }
        #endif
    }

    func stop() {
        generation += 1
        (measured, note, problem) = (nil, nil, nil)
        recent = []
        failures = 0
        #if !targetEnvironment(simulator)
        camera.stop()
        stereoCamera?.stop()
        #endif
    }

    func setZoom(_ zoom: Double) {
        #if !targetEnvironment(simulator)
        if method == .size || method == .tilt { camera.setZoom(zoom) }
        #endif
    }

    // MARK: LiDAR

    private func show(_ depth: Double?, _ generation: Int) {
        guard generation == self.generation else { return }
        guard let depth else {
            measured = nil
            note = "Nothing came back. It may be too far away, shiny or see-through."
            return
        }
        // Eased a little, but quick to follow a new target.
        let previous = measured?.distance ?? depth
        let distance = abs(depth - previous) > 0.05 * previous ? depth : previous + (depth - previous) * 0.2
        measured = RangeMath.lidar(distance: distance)
        note = depth > 4.8 ? "This is at the limit of the LiDAR. Try two lenses instead." : nil
        if (1...4.5).contains(distance) { lidarReference = distance }
    }

    // MARK: Two lenses

    private var correctionKey: String { "lensCorrection.\(lensPair?.second.rawValue ?? "")" }

    private var correction: SIMD2<Float> {
        guard let saved = UserDefaults.standard.array(forKey: correctionKey) as? [Double], saved.count == 2 else { return .zero }
        return SIMD2(Float(saved[0]), Float(saved[1]))
    }

    private func startStereo(_ generation: Int) async throws {
        guard let lensPair else { throw CameraProblem.failed("This iPhone can't use two back lenses at once.") }
        let camera = stereoCamera ?? StereoCamera(pair: lensPair)
        stereoCamera = camera
        isCalibrated = UserDefaults.standard.object(forKey: correctionKey) != nil
        try await camera.start(correction: correction) { [weak self] reading in
            Task { @MainActor in self?.show(reading, generation) }
        }
        guard generation == self.generation else { return }
        previewLayer = camera.previewLayer
    }

    private func show(_ reading: StereoReading, _ generation: Int) {
        guard generation == self.generation else { return }
        lensSpacing = Double(reading.geometry.baseline) * 1000
        guard case .success(let match) = reading.result else {
            failures += 1
            // One bad picture is no reason to lose the reading.
            if failures > 5, case .failure(let problem) = reading.result {
                recent = []
                measured = nil
                note = problem.message
            }
            return
        }
        failures = 0
        note = nil
        // Start over when the iPhone is aimed at something else.
        if let middle = Self.middle(recent), abs(match.inverseDistance - middle) > 6 * max(0.004, match.matchingError) {
            recent = Array(recent.suffix(2)).filter {
                guard case .success(let old) = $0.result else { return false }
                return abs(old.inverseDistance - match.inverseDistance) < 6 * max(0.004, match.matchingError)
            }
        }
        recent.append(reading)
        recent.removeFirst(max(0, recent.count - Self.historyLength))
        guard recent.count >= 3, let middle = Self.middle(recent) else { return }
        let values = Self.matches(recent)
        let spread = values.map { abs($0.inverseDistance - middle) }.reduce(0, +) / Float(values.count)
        let matching = max(spread, values.map(\.matchingError).reduce(0, +) / Float(values.count))
        measured = RangeMath.stereo(
            inverse: Double(middle), matchingError: Double(matching), baseline: Double(reading.geometry.baseline),
            isCalibrated: isCalibrated)
        if measured == nil { note = "The lenses need matching. Use the button below." }
    }

    private static func matches(_ readings: [StereoReading]) -> [StereoMatch] { readings.compactMap { try? $0.result.get() } }

    private static func middle(_ readings: [StereoReading]) -> Float? {
        let values = matches(readings).map(\.inverseDistance).sorted()
        return values.isEmpty ? nil : values[values.count / 2]
    }

    var canCalibrate: Bool { method == .stereo && recent.count >= 5 }

    /// Removes the constant error of the lenses, using a target whose distance is known. Nil means very far away.
    func calibrate(distance: Double?) {
        let inverse = distance.map { Float(1 / $0) } ?? 0
        let found = recent.compactMap { reading in
            (try? reading.result.get()).map { reading.geometry.misalignment($0, knownInverse: inverse) }
        }
        guard !found.isEmpty else { return }
        let average = found.reduce(SIMD2<Float>.zero, +) / Float(found.count)
        UserDefaults.standard.set([Double(average.x), Double(average.y)], forKey: correctionKey)
        useNewCorrection()
    }

    func removeCalibration() {
        UserDefaults.standard.removeObject(forKey: correctionKey)
        useNewCorrection()
    }

    private func useNewCorrection() {
        isCalibrated = UserDefaults.standard.object(forKey: correctionKey) != nil
        stereoCamera?.setCorrection(correction)
        recent = []
        measured = nil
    }

    // MARK: Simulator

    #if targetEnvironment(simulator)
    private func showSample(_ method: RangeMethod) {
        fieldOfView = 67
        switch method {
        case .lidar: measured = RangeMath.lidar(distance: 2.43)
        case .stereo:
            lensSpacing = 20
            measured = RangeMath.stereo(inverse: 0.125, matchingError: 0.001, baseline: 0.02, isCalibrated: false)
        case .size, .tilt: break
        }
    }
    #endif
}
