import AVFoundation
import CoreMotion

/// The TrueDepth camera, which measures depth with a projected dot pattern.
///
/// It uses the camera directly instead of ARKit's face tracking, because that gives the full 640 × 480
/// depth 30 times a second, without smoothing, and for any object.
final class FrontDepthCamera: NSObject, DepthCamera, AVCaptureDataOutputSynchronizerDelegate, @unchecked Sendable {
    static var isAvailable: Bool { device != nil }

    private static var device: AVCaptureDevice? {
        .default(.builtInTrueDepthCamera, for: .video, position: .front)
    }

    // Everything below is only used on this queue.
    private let queue = DispatchQueue(label: "front-depth-camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let depthOutput = AVCaptureDepthDataOutput()
    private var synchronizer: AVCaptureDataOutputSynchronizer?
    private var isConfigured = false
    private var lensMap: LensMap?
    private let gyroscope = GyroscopeHistory()
    private var lastTime: TimeInterval?

    private var wantsFrame: @Sendable () -> Bool = { false }
    private var onFrame: @Sendable (CameraFrame) -> Void = { _ in }

    func start(
        wantsFrame: @escaping @Sendable () -> Bool,
        onFrame: @escaping @Sendable (CameraFrame) -> Void,
        onProblem: @escaping @Sendable (CameraProblem) -> Void
    ) {
        queue.async { [self] in
            self.wantsFrame = wantsFrame
            self.onFrame = onFrame
            do {
                if !isConfigured { try configure() }
                isConfigured = true
                gyroscope.start()
                session.startRunning()
            } catch let problem as CameraProblem {
                onProblem(problem)
            } catch {
                onProblem(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        queue.async { [self] in
            session.stopRunning()
            gyroscope.stop()
            wantsFrame = { false }
            onFrame = { _ in }
        }
    }

    private func configure() throws {
        guard let device = Self.device else { throw CameraProblem.noDepthSensor }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraProblem.failed("The front camera is not available.") }
        session.addInput(input)
        guard session.canAddOutput(videoOutput) else { throw CameraProblem.failed("The front camera gives no video.") }
        session.addOutput(videoOutput)
        guard session.canAddOutput(depthOutput) else { throw CameraProblem.failed("The front camera gives no depth.") }
        session.addOutput(depthOutput)

        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        depthOutput.alwaysDiscardsLateDepthData = true
        // Filtering blends frames together, which would smear a moving camera's measurements.
        depthOutput.isFilteringEnabled = false

        // Take the sharpest depth, and with it the smallest video: color is only needed at the same size.
        // 32-bit values matter, because 16-bit depth moves in steps of 0.25 mm at arm's length.
        var best: (format: AVCaptureDevice.Format, depth: AVCaptureDevice.Format, score: Int)?
        for format in device.formats {
            let video = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard format.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 30 }) else { continue }
            for depth in format.supportedDepthDataFormats {
                let size = CMVideoFormatDescriptionGetDimensions(depth.formatDescription)
                guard size.width * 3 == size.height * 4 else { continue }
                let isPrecise = [kCVPixelFormatType_DepthFloat32, kCVPixelFormatType_DisparityFloat32]
                    .contains(CMFormatDescriptionGetMediaSubType(depth.formatDescription))
                let score = Int(size.width) * 100_000 + (isPrecise ? 50_000 : 0) - Int(video.width)
                if score > best?.score ?? .min { best = (format, depth, score) }
            }
        }
        guard let best else { throw CameraProblem.failed("The front camera has no usable depth format.") }
        try device.lockForConfiguration()
        device.activeFormat = best.format
        device.activeDepthDataFormat = best.depth
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
        device.unlockForConfiguration()

        // A mirrored or turned picture would no longer match the camera's calibration.
        for output in [videoOutput, depthOutput] {
            guard let connection = output.connections.first else { continue }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
        }

        let synchronizer = AVCaptureDataOutputSynchronizer(dataOutputs: [depthOutput, videoOutput])
        synchronizer.setDelegate(self, queue: queue)
        self.synchronizer = synchronizer
    }

    func dataOutputSynchronizer(
        _ synchronizer: AVCaptureDataOutputSynchronizer, didOutput collection: AVCaptureSynchronizedDataCollection
    ) {
        guard let depth = collection.synchronizedData(for: depthOutput) as? AVCaptureSynchronizedDepthData,
              !depth.depthDataWasDropped, wantsFrame() else { return }
        let video = collection.synchronizedData(for: videoOutput) as? AVCaptureSynchronizedSampleBufferData
        let image = video.flatMap { $0.sampleBufferWasDropped ? nil : CMSampleBufferGetImageBuffer($0.sampleBuffer) }
        guard let raw = convert(depth.depthData, image: image) else { return }
        let time = depth.timestamp.seconds
        let rotation = lastTime.flatMap { gyroscope.rotation(from: $0, to: time) }
        lastTime = time
        onFrame(CameraFrame(depth: raw, time: time, rotation: rotation, startPose: gyroscope.uprightPose))
    }

    private func convert(_ data: AVDepthData, image: CVPixelBuffer?) -> RawDepthFrame? {
        guard let calibration = data.cameraCalibrationData else { return nil }
        let data = data.depthDataType == kCVPixelFormatType_DepthFloat32
            ? data : data.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let map = data.depthDataMap
        let (width, height) = (CVPixelBufferGetWidth(map), CVPixelBufferGetHeight(map))
        let lens: LensMap
        if let lensMap, lensMap.fits(calibration, width: width, height: height) {
            lens = lensMap
        } else {
            lens = LensMap(calibration, width: width, height: height)
            lensMap = lens
        }

        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(map)
        var frame = RawDepthFrame(width: width, height: height, intrinsics: lens.intrinsics, depth: [])
        frame.depth = lens.correction.straighten { x, y in
            base.load(fromByteOffset: y * rowBytes + x * 4, as: Float.self)
        }
        if let image, CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA {
            CVPixelBufferLockBaseAddress(image, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            if let pixels = CVPixelBufferGetBaseAddress(image) {
                let imageRowBytes = CVPixelBufferGetBytesPerRow(image)
                let (imageWidth, imageHeight) = (CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image))
                frame.color = (0..<(width * height)).map { i in
                    guard let place = lens.correction.nearest(i) else { return SIMD4(0, 0, 0, 255) }
                    let x = (place.x * 2 + 1) * imageWidth / (2 * width)
                    let y = (place.y * 2 + 1) * imageHeight / (2 * height)
                    let bgra = pixels.load(fromByteOffset: y * imageRowBytes + x * 4, as: SIMD4<UInt8>.self)
                    return SIMD4(bgra.z, bgra.y, bgra.x, 255)
                }
            }
        }
        return frame
    }
}

/// The front camera's calibration at the size of the depth image.
private struct LensMap {
    let intrinsics: Intrinsics
    let correction: LensCorrection
    private let focalLength: Float

    init(_ calibration: AVCameraCalibrationData, width: Int, height: Int) {
        let size = calibration.intrinsicMatrixReferenceDimensions
        let matrix = calibration.intrinsicMatrix
        focalLength = matrix.columns.0.x
        intrinsics = Intrinsics(fx: matrix.columns.0.x, fy: matrix.columns.1.y, cx: matrix.columns.2.x, cy: matrix.columns.2.y)
            .scaled(fromWidth: Float(size.width), height: Float(size.height), toWidth: width, height: height)
        let table = calibration.lensDistortionLookupTable.map { data in
            data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        } ?? []
        correction = LensCorrection(
            table: table, width: width, height: height,
            centerX: Float(calibration.lensDistortionCenter.x / size.width) * Float(width) - 0.5,
            centerY: Float(calibration.lensDistortionCenter.y / size.height) * Float(height) - 0.5)
    }

    func fits(_ calibration: AVCameraCalibrationData, width: Int, height: Int) -> Bool {
        correction.width == width && correction.height == height && focalLength == calibration.intrinsicMatrix.columns.0.x
    }
}

/// Remembers recent gyroscope readings to work out how the phone turned between two frames.
private final class GyroscopeHistory: @unchecked Sendable {
    private let motion = CMMotionManager()
    private let queue = OperationQueue()
    private let lock = NSLock()
    private var readings: [(time: TimeInterval, rate: SIMD3<Float>)] = []
    private var up = SIMD3<Float>(-1, 0, 0)

    /// Phone axes (x right, y up, z out of the screen) in the front camera's axes. Its image rows run down the phone.
    private static func toCamera(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(-v.y, v.x, v.z) }

    func start() {
        queue.maxConcurrentOperationCount = 1
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(to: queue) { [weak self] data, _ in
            guard let self, let data else { return }
            let rate = SIMD3(Float(data.rotationRate.x), Float(data.rotationRate.y), Float(data.rotationRate.z))
            let down = SIMD3(Float(data.gravity.x), Float(data.gravity.y), Float(data.gravity.z))
            lock.withLock {
                readings.append((data.timestamp, Self.toCamera(rate)))
                if readings.count > 300 { readings.removeFirst(100) }
                up = Self.toCamera(-down)
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        lock.withLock { readings = [] }
    }

    /// The rotation from the camera at `end` to the camera at `start`.
    func rotation(from start: TimeInterval, to end: TimeInterval) -> Pose? {
        let readings = lock.withLock { self.readings }
        guard end > start, end - start < 1, let first = readings.first, first.time <= start else { return nil }
        var turn = Pose()
        var time = start
        for reading in readings where reading.time > start {
            let until = min(reading.time, end)
            turn = turn * Pose(rotation: reading.rate * Float(until - time))
            time = until
            if time >= end { break }
        }
        return turn
    }

    /// A camera pose at the origin that makes y point up, looking toward negative z.
    var uprightPose: Pose {
        let y = lock.withLock { up }.normalized
        let forward = SIMD3<Float>(0, 0, 1)
        var z = y * forward.dot(y) - forward
        if z.length < 0.1 { z = y * y.x - SIMD3(1, 0, 0) }
        z = z.normalized
        let x = y.cross(z)
        return Pose(x: SIMD3(x.x, y.x, z.x), y: SIMD3(x.y, y.y, z.y), z: SIMD3(x.z, y.z, z.z))
    }
}
