import ARKit

/// The LiDAR scanner, through ARKit, which also tracks where the phone is from the camera image and motion sensors.
final class BackDepthCamera: NSObject, DepthCamera, ARSessionDelegate, @unchecked Sendable {
    static var isAvailable: Bool { ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) }

    private let queue = DispatchQueue(label: "back-depth-camera", qos: .userInitiated)
    private let session = ARSession()

    // Set in `start` before the session runs, and read on `queue` after that.
    private var wantsFrame: @Sendable () -> Bool = { false }
    private var onFrame: @Sendable (CameraFrame) -> Void = { _ in }
    private var onProblem: @Sendable (CameraProblem) -> Void = { _ in }

    func start(
        wantsFrame: @escaping @Sendable () -> Bool,
        onFrame: @escaping @Sendable (CameraFrame) -> Void,
        onProblem: @escaping @Sendable (CameraProblem) -> Void
    ) {
        guard Self.isAvailable else { onProblem(.noDepthSensor); return }
        queue.async { [self] in
            self.wantsFrame = wantsFrame
            self.onFrame = onFrame
            self.onProblem = onProblem
            session.delegateQueue = queue
            session.delegate = self
            let configuration = ARWorldTrackingConfiguration()
            // Not the smoothed variant: the scan does its own averaging, and smoothing lags behind the camera.
            configuration.frameSemantics = .sceneDepth
            session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        }
    }

    func stop() {
        queue.async { [self] in
            session.pause()
            wantsFrame = { false }
            onFrame = { _ in }
            onProblem = { _ in }
        }
    }

    func session(_ session: ARSession, didFailWithError error: any Error) {
        let isDenied = (error as? ARError)?.code == .cameraUnauthorized
        onProblem(isDenied ? .noPermission : .failed(error.localizedDescription))
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard case .normal = frame.camera.trackingState, let depth = frame.sceneDepth, wantsFrame() else { return }
        guard let raw = convert(frame, depth) else { return }
        onFrame(CameraFrame(depth: raw, time: frame.timestamp, worldPose: Self.pose(frame.camera.transform)))
    }

    /// ARKit's camera looks along negative z with y up. The scanner's looks along positive z with y down.
    private static func pose(_ m: simd_float4x4) -> Pose {
        func column(_ c: SIMD4<Float>) -> SIMD3<Float> { SIMD3(c.x, c.y, c.z) }
        return Pose(x: column(m.columns.0), y: -column(m.columns.1), z: -column(m.columns.2), t: column(m.columns.3))
    }

    private func convert(_ frame: ARFrame, _ data: ARDepthData) -> RawDepthFrame? {
        let map = data.depthMap
        let (width, height) = (CVPixelBufferGetWidth(map), CVPixelBufferGetHeight(map))
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32 else { return nil }
        let image = frame.capturedImage
        let size = frame.camera.imageResolution
        let matrix = frame.camera.intrinsics
        let intrinsics = Intrinsics(fx: matrix.columns.0.x, fy: matrix.columns.1.y, cx: matrix.columns.2.x, cy: matrix.columns.2.y)
            .scaled(fromWidth: Float(size.width), height: Float(size.height), toWidth: width, height: height)
        var result = RawDepthFrame(width: width, height: height, intrinsics: intrinsics, depth: [])
        result.depth = Self.read(map, as: Float.self)
        if let confidence = data.confidenceMap {
            // Low confidence still helps where nothing better is available.
            result.confidence = Self.read(confidence, as: UInt8.self).map { [0.1, 0.5, 1][min(Int($0), 2)] }
        }
        result.color = Self.color(image, width: width, height: height)
        return result
    }

    private static func read<Value: BitwiseCopyable>(_ buffer: CVPixelBuffer, as type: Value.Type) -> [Value] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return [] }
        let (width, rowBytes) = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetBytesPerRow(buffer))
        return (0..<CVPixelBufferGetHeight(buffer)).flatMap { row in
            UnsafeRawBufferPointer(start: base + row * rowBytes, count: width * MemoryLayout<Value>.stride)
                .bindMemory(to: Value.self)
        }
    }

    /// Picks the camera color for each depth pixel. The camera delivers brightness and color separately.
    private static func color(_ image: CVPixelBuffer, width: Int, height: Int) -> [SIMD4<UInt8>] {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else { return [] }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(image, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(image, 1) else { return [] }
        let (lumaRow, chromaRow) = (CVPixelBufferGetBytesPerRowOfPlane(image, 0), CVPixelBufferGetBytesPerRowOfPlane(image, 1))
        let (imageWidth, imageHeight) = (CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image))
        var color: [SIMD4<UInt8>] = []
        color.reserveCapacity(width * height)
        func byte(_ value: Float) -> UInt8 { UInt8(max(0, min(255, value))) }
        for v in 0..<height {
            let y = (2 * v + 1) * imageHeight / (2 * height)
            for u in 0..<width {
                let x = (2 * u + 1) * imageWidth / (2 * width)
                let brightness = Float(luma.load(fromByteOffset: y * lumaRow + x, as: UInt8.self))
                let pair = chroma + y / 2 * chromaRow + x / 2 * 2
                let blue = Float(pair.load(as: UInt8.self)) - 128
                let red = Float(pair.load(fromByteOffset: 1, as: UInt8.self)) - 128
                color.append(SIMD4(
                    byte(brightness + 1.402 * red),
                    byte(brightness - 0.344 * blue - 0.714 * red),
                    byte(brightness + 1.772 * blue), 255))
            }
        }
        return color
    }
}
