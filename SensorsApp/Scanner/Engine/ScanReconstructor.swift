import Foundation

struct ScanSettings: Sendable {
    var sensor: SensorModel
    /// Edge length of a voxel in the finished scan, in meters.
    var detail: Float
    /// Edge length of a voxel while scanning. Coarser, so that tracking keeps up.
    var liveDetail: Float
    /// The least distance around a surface that voxels are kept for. Must be well above the sensor's noise.
    var minTruncation: Float
    /// How far ARKit's movement between two frames may be corrected, in radians and meters. Small, because
    /// LiDAR depth is noisy and would otherwise make the pose wander.
    var trackingError: Float = 0.0002
    /// How far a frame may move in one finishing pass.
    var finishingError: Float
    var finishingPasses: Int
    var maxBlocks = 100_000
    var maxKeyframes: Int
    /// Loose pieces smaller than this share of the largest piece are dropped.
    var smallestPiece: Double

    static func front(detail: Float, maxDistance: Float) -> ScanSettings {
        var sensor = SensorModel.trueDepth
        sensor.maxDepth = maxDistance
        return ScanSettings(sensor: sensor, detail: detail, liveDetail: max(detail, 0.002), minTruncation: 0.004,
                            finishingError: 0.004, finishingPasses: 4, maxKeyframes: 240, smallestPiece: 0.02)
    }

    static func back(detail: Float, maxDistance: Float) -> ScanSettings {
        var sensor = SensorModel.lidar
        sensor.maxDepth = maxDistance
        return ScanSettings(sensor: sensor, detail: detail, liveDetail: max(detail, 0.01), minTruncation: 0.04,
                            finishingError: 0.0005, finishingPasses: 2, maxKeyframes: 400, smallestPiece: 0.005)
    }

    func volume(voxelSize: Float) -> VoxelVolume {
        VoxelVolume(voxelSize: voxelSize, truncation: max(4 * voxelSize, minTruncation), maxBlocks: maxBlocks)
    }
}

/// What other sensors say about how the camera moved.
enum MotionHint: Sendable {
    case none
    /// The gyroscope's rotation from the current camera to the previous frame's camera.
    case rotation(Pose)
    /// ARKit's camera pose.
    case world(Pose)
}

enum ScanStatus: Sendable, Equatable {
    /// No usable surface in range yet.
    case nothingInRange
    case scanning
    /// Still tracking, but moving fast enough to blur the scan.
    case tooFast
    /// The frame doesn't match the scan. Pointing back at a scanned part continues it.
    case lost
    /// The scan has reached its memory limit.
    case full
}

/// Turns a stream of depth frames into a mesh. Use it from one thread at a time.
final class ScanReconstructor: @unchecked Sendable {
    let settings: ScanSettings
    private(set) var volume: VoxelVolume
    private(set) var pose: Pose
    private(set) var changedBlocks: Set<Int32> = []
    private(set) var keyframes: [Keyframe] = []

    private let startPose: Pose
    /// The movement during the last frame, assumed to continue.
    private var velocity = Pose()
    private var lastFrame: DepthFrame?
    private var lastHintPose: Pose?
    private var isLost = false
    private var recoveryAttempt = 0
    /// Keyframes are thinned out when there are too many, and then taken less often.
    private var keyframeSpacing: Float = 1

    struct Keyframe {
        var pose: Pose
        var weight: Float
        fileprivate var data: PackedFrame
    }

    /// `startPose` only decides how the finished scan is turned.
    init(settings: ScanSettings, startPose: Pose = Pose()) {
        self.settings = settings
        self.startPose = startPose
        pose = startPose
        volume = settings.volume(voxelSize: settings.liveDetail)
    }

    func takeChangedBlocks() -> Set<Int32> {
        defer { changedBlocks = [] }
        return changedBlocks
    }

    // MARK: Live scanning

    /// Adds a frame. `elapsed` is the time in seconds since the previous one.
    func add(_ raw: RawDepthFrame, hint: MotionHint, elapsed: Float) -> ScanStatus {
        let frame = DepthFrame(raw, sensor: settings.sensor)
        guard frame.validCount > frame.count / 100 else { return lastFrame == nil ? .nothingInRange : miss(hint) }

        guard let lastFrame else {
            if case .world(let world) = hint { pose = world; lastHintPose = world }
            integrate(frame, raw, weight: 1)
            return .scanning
        }

        let points = frame.points(atMost: 10_000)
        let previous = pose
        var best: Alignment
        if case .world(let world) = hint, let lastHintPose {
            // ARKit follows the camera image, which is steadier than LiDAR depth. The depth only corrects its drift.
            let expected = pose * lastHintPose.inverse * world
            let prior = PosePrior(pose: expected, rotationError: settings.trackingError, positionError: settings.trackingError)
            best = FrameAligner.align(points, to: volume, from: expected, prior: prior, sensor: settings.sensor)
            if best.overlap > 0.3, best.agreement < 0.5 { best.pose = expected }
            self.lastHintPose = world
        } else {
            best = track(points, lastFrame, hint)
            guard isGood(best) else { return miss(hint) }
        }

        isLost = false
        pose = best.pose
        let movement = previous.inverse * pose
        velocity = movement
        self.lastFrame = frame

        // Both cameras read out line by line, so fast movement bends the frame.
        let time = max(elapsed, 1 / 60)
        let speed = max(movement.rotationVector.length / time / 1.2, movement.t.length / time / 0.5)
        if speed > 2 { return .tooFast }
        integrate(frame, raw, weight: 1 / (1 + speed * speed))
        if volume.isFull { return .full }
        return speed > 1 ? .tooFast : .scanning
    }

    private func isGood(_ alignment: Alignment) -> Bool { alignment.overlap > 0.25 && alignment.agreement > 0.6 }

    private func track(_ points: [FramePoint], _ lastFrame: DepthFrame, _ hint: MotionHint) -> Alignment {
        // The scanned thing may be moving instead of the phone, so the gyroscope is one guess and
        // continuing the last movement is another.
        var guesses = isLost ? [] : [pose * velocity]
        if case .rotation(let rotation) = hint {
            var guess = Pose(x: rotation.x, y: rotation.y, z: rotation.z)
            guess.t = velocity.t
            guesses.append(pose * guess)
        }
        if guesses.isEmpty || isLost { guesses.append(pose) }

        let coarse = stride(from: 0, to: points.count, by: max(1, points.count / 2500)).map { points[$0] }
        var candidates = guesses.map { guess in
            FrameAligner.align(coarse, to: lastFrame, at: pose, from: guess, prior: loosePrior(guess),
                               sensor: settings.sensor, reach: isLost ? 0.08 : 0.03, iterations: isLost ? 20 : 10)
        }
        if isLost, !keyframes.isEmpty {
            // Try a few earlier views each time, so that returning to any scanned part picks up the scan again.
            for i in 0..<4 {
                let keyframe = keyframes[(recoveryAttempt * 4 + i) * 7 % keyframes.count]
                let view = DepthFrame(keyframe.data.unpacked, sensor: settings.sensor)
                candidates.append(FrameAligner.align(
                    coarse, to: view, at: keyframe.pose, from: keyframe.pose, prior: loosePrior(keyframe.pose),
                    sensor: settings.sensor, reach: 0.1, iterations: 20))
            }
            recoveryAttempt += 1
        }
        let start = candidates
            .map { FrameAligner.check(coarse, $0, volume, settings.sensor) }
            .max { $0.agreement * min($0.overlap, 0.6) < $1.agreement * min($1.overlap, 0.6) }!
        return FrameAligner.align(points, to: volume, from: start.pose, prior: loosePrior(start.pose), sensor: settings.sensor)
    }

    private func loosePrior(_ pose: Pose) -> PosePrior { PosePrior(pose: pose, rotationError: 0.02, positionError: 0.01) }

    private func miss(_ hint: MotionHint) -> ScanStatus {
        isLost = true
        velocity = Pose()
        if case .world = hint { return .nothingInRange }
        return .lost
    }

    private func integrate(_ frame: DepthFrame, _ raw: RawDepthFrame, weight: Float) {
        changedBlocks.formUnion(volume.integrate(frame, pose: pose, weight: weight))
        lastFrame = frame

        if let last = keyframes.last {
            let movement = last.pose.inverse * pose
            let distance = max(movement.t.length / (0.04 * settings.sensor.maxDepth), movement.rotationVector.length / 0.05)
            // Wait for a steady moment, but not so long that a part of the scan is left out.
            guard distance > (weight > 0.4 ? keyframeSpacing : 2 * keyframeSpacing) else { return }
        }
        keyframes.append(Keyframe(pose: pose, weight: weight, data: PackedFrame(raw, maxDepth: settings.sensor.maxDepth)))
        if keyframes.count > settings.maxKeyframes {
            keyframes = keyframes.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            keyframeSpacing *= 2
        }
    }

    // MARK: Finishing

    /// Goes over the whole scan again and builds the final mesh at full detail.
    ///
    /// While scanning, a frame can only be compared with what came before it. Here every kept frame is compared
    /// with all the others a few times, which spreads out the drift between the start and the end of the scan.
    func finish(progress: (Double) -> Void = { _ in }) -> ScanMesh {
        guard !keyframes.isEmpty else { return ScanMesh() }
        let passes = settings.finishingPasses
        // Give back the memory of the live scan first.
        volume = settings.volume(voxelSize: settings.liveDetail)
        lastFrame = nil
        let total = Double(keyframes.count * (2 * passes + 1))
        var done = 0.0
        func step() { done += 1; progress(done / total) }

        for _ in 0..<passes {
            let model = settings.volume(voxelSize: settings.liveDetail)
            for keyframe in keyframes {
                model.integrate(DepthFrame(keyframe.data.unpacked, sensor: settings.sensor), pose: keyframe.pose, weight: keyframe.weight)
                step()
            }
            for i in keyframes.indices {
                let frame = DepthFrame(keyframes[i].data.unpacked, sensor: settings.sensor)
                let prior = PosePrior(pose: keyframes[i].pose, rotationError: settings.finishingError, positionError: settings.finishingError)
                let result = FrameAligner.align(frame.points(atMost: 10_000), to: model, from: keyframes[i].pose,
                                                prior: prior, sensor: settings.sensor)
                if isGood(result) { keyframes[i].pose = result.pose }
                step()
            }
        }

        let model = settings.volume(voxelSize: settings.detail)
        for keyframe in keyframes {
            model.integrate(DepthFrame(keyframe.data.unpacked, sensor: settings.sensor), pose: keyframe.pose, weight: keyframe.weight)
            step()
        }
        var mesh = model.mesh(minWeight: Int(VoxelVolume.fullWeight * 0.35))
        mesh.removeSmallPieces(below: settings.smallestPiece)
        mesh.computeNormals()
        return mesh
    }
}

/// A frame in less memory, so that hundreds of them can be kept.
private struct PackedFrame {
    let width: Int
    let height: Int
    let intrinsics: Intrinsics
    let unit: Float
    let depth: [UInt16]
    let confidence: [UInt8]
    /// Red, green and blue of only the pixels that have depth. No others are ever used, and they are often the most.
    let color: [UInt8]

    init(_ frame: RawDepthFrame, maxDepth: Float) {
        width = frame.width
        height = frame.height
        intrinsics = frame.intrinsics
        let unit = maxDepth / 65535
        self.unit = unit
        depth = frame.depth.map { $0 > 0 && $0 <= maxDepth ? UInt16(($0 / unit).rounded()) : 0 }
        confidence = frame.confidence.map { UInt8(($0 * 255).rounded()) }
        var color: [UInt8] = []
        if !frame.color.isEmpty {
            color.reserveCapacity(3 * depth.reduce(0) { $0 + ($1 > 0 ? 1 : 0) })
            for (depth, pixel) in zip(depth, frame.color) where depth > 0 {
                color.append(pixel.x)
                color.append(pixel.y)
                color.append(pixel.z)
            }
        }
        self.color = color
    }

    var unpacked: RawDepthFrame {
        RawDepthFrame(width: width, height: height, intrinsics: intrinsics, depth: depth.map { Float($0) * unit },
                      confidence: confidence.map { Float($0) / 255 }, color: unpackedColor)
    }

    private var unpackedColor: [SIMD4<UInt8>] {
        guard !color.isEmpty else { return [] }
        var next = 0
        return depth.map { depth in
            guard depth > 0 else { return .zero }
            defer { next += 3 }
            return SIMD4(color[next], color[next + 1], color[next + 2], 255)
        }
    }
}
