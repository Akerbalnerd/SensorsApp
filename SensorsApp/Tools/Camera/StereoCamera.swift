import AVFoundation

struct StereoReading: Sendable {
    var result: Result<StereoMatch, StereoProblem>
    var geometry: StereoGeometry
}

/// Two back lenses at the same moment, compared to find the distance of the aim point.
///
/// Prefers the main and telephoto lenses, because a longer lens sees smaller shifts. The iPhone knows from the factory
/// how its lenses sit relative to each other.
final class StereoCamera: NSObject, @unchecked Sendable {
    struct Pair: Sendable {
        var virtual: AVCaptureDevice.DeviceType
        var second: AVCaptureDevice.DeviceType
        var name: String

        static let all = [
            Pair(virtual: .builtInDualCamera, second: .builtInTelephotoCamera, name: "main and telephoto"),
            Pair(virtual: .builtInDualWideCamera, second: .builtInUltraWideCamera, name: "main and ultra wide"),
        ]

        /// The best one this iPhone has.
        static var available: Pair? {
            guard AVCaptureMultiCamSession.isMultiCamSupported else { return nil }
            return all.first { AVCaptureDevice.default($0.virtual, for: .video, position: .back) != nil }
        }
    }

    @MainActor let previewLayer: AVCaptureVideoPreviewLayer
    let pair: Pair

    // Everything below is only used on this queue, apart from handing the session to the preview.
    private let queue = DispatchQueue(label: "stereo-camera", qos: .userInitiated)
    private let session = AVCaptureMultiCamSession()
    private let mainOutput = AVCaptureVideoDataOutput()
    private let secondOutput = AVCaptureVideoDataOutput()
    private var synchronizer: AVCaptureDataOutputSynchronizer?
    private var mainToSecond = Pose()
    private var isConfigured = false
    private var correction = SIMD2<Float>.zero
    private var lastTime = 0.0
    /// The latest match, and how many pictures ago the whole range of distances was searched.
    private var previous: StereoMatch?
    private var picturesSinceSearch = 0
    private let matcher = StereoMatcher()
    private var onReading: @Sendable (StereoReading) -> Void = { _ in }

    @MainActor init(pair: Pair) {
        self.pair = pair
        previewLayer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
        previewLayer.videoGravity = .resizeAspectFill
        super.init()
    }

    @MainActor func start(correction: SIMD2<Float>, onReading: @escaping @Sendable (StereoReading) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraProblem.noPermission }
        nonisolated(unsafe) let layer = previewLayer
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                continuation.resume(with: Result {
                    if !isConfigured { try configure(preview: layer) }
                    isConfigured = true
                    self.correction = correction
                    self.onReading = onReading
                    session.startRunning()
                })
            }
        }
    }

    func setCorrection(_ correction: SIMD2<Float>) {
        queue.async { [self] in (self.correction, previous) = (correction, nil) }
    }

    func stop() {
        queue.async { [self] in
            session.stopRunning()
            previous = nil
            onReading = { _ in }
        }
    }

    private func configure(preview: AVCaptureVideoPreviewLayer) throws {
        let failure = CameraProblem.failed("The two cameras could not be used together.")
        guard let device = AVCaptureDevice.default(pair.virtual, for: .video, position: .back),
              let main = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let second = AVCaptureDevice.default(pair.second, for: .video, position: .back) else { throw failure }
        guard let data = AVCaptureDevice.extrinsicMatrix(from: main, to: second),
              data.count >= MemoryLayout<matrix_float4x3>.size else {
            throw CameraProblem.failed("This iPhone doesn't say how its lenses are placed.")
        }
        let matrix = data.withUnsafeBytes { $0.loadUnaligned(as: matrix_float4x3.self) }
        mainToSecond = Pose(
            x: matrix.columns.0, y: matrix.columns.1, z: matrix.columns.2, t: matrix.columns.3 / 1000) // Millimeters.

        let input = try AVCaptureDeviceInput(device: device)
        do {
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            guard session.canAddInput(input) else { throw failure }
            session.addInputWithNoConnections(input)
            guard let mainPort = input.ports(
                    for: .video, sourceDeviceType: .builtInWideAngleCamera, sourceDevicePosition: .back).first,
                  let secondPort = input.ports(
                    for: .video, sourceDeviceType: pair.second, sourceDevicePosition: .back).first else { throw failure }
            for (output, port) in [(mainOutput, mainPort), (secondOutput, secondPort)] {
                output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                ]
                output.alwaysDiscardsLateVideoFrames = true
                guard session.canAddOutput(output) else { throw failure }
                session.addOutputWithNoConnections(output)
                let connection = AVCaptureConnection(inputPorts: [port], output: output)
                guard session.canAddConnection(connection) else { throw failure }
                session.addConnection(connection)
                guard connection.isCameraIntrinsicMatrixDeliverySupported else {
                    throw CameraProblem.failed("This iPhone doesn't give the calibration of its lenses.")
                }
                connection.isCameraIntrinsicMatrixDeliveryEnabled = true
                // Steadying bends the picture, which would no longer match the calibration.
                if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
            }
            let connection = AVCaptureConnection(inputPort: mainPort, videoPreviewLayer: preview)
            guard session.canAddConnection(connection) else { throw failure }
            session.addConnection(connection)
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        }
        try chooseFormat(device, input: input)

        let synchronizer = AVCaptureDataOutputSynchronizer(dataOutputs: [mainOutput, secondOutput])
        synchronizer.setDelegate(self, queue: queue)
        self.synchronizer = synchronizer
    }

    /// The sharpest pictures the iPhone can take with both lenses at once.
    private func chooseFormat(_ device: AVCaptureDevice, input: AVCaptureDeviceInput) throws {
        func width(_ format: AVCaptureDevice.Format) -> Int32 {
            CMVideoFormatDescriptionGetDimensions(format.formatDescription).width
        }
        let slow = CMTime(value: 1, timescale: 15)
        let formats = device.formats.filter { format in
            format.isMultiCamSupported
                && CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 15 && $0.maxFrameRate >= 15 }
        }
        input.videoMinFrameDurationOverride = slow
        for format in formats.sorted(by: { width($0) > width($1) }) {
            try device.lockForConfiguration()
            device.activeFormat = format
            device.activeVideoMinFrameDuration = slow
            device.unlockForConfiguration()
            if session.hardwareCost <= 1 { return }
        }
        throw CameraProblem.failed("The two cameras have no usable picture size in common.")
    }
}

extension StereoCamera: AVCaptureDataOutputSynchronizerDelegate {
    func dataOutputSynchronizer(
        _ synchronizer: AVCaptureDataOutputSynchronizer, didOutput collection: AVCaptureSynchronizedDataCollection
    ) {
        guard let main = collection.synchronizedData(for: mainOutput) as? AVCaptureSynchronizedSampleBufferData,
              let second = collection.synchronizedData(for: secondOutput) as? AVCaptureSynchronizedSampleBufferData,
              !main.sampleBufferWasDropped, !second.sampleBufferWasDropped,
              main.timestamp.seconds - lastTime > 0.1,
              let mainImage = CMSampleBufferGetImageBuffer(main.sampleBuffer),
              let secondImage = CMSampleBufferGetImageBuffer(second.sampleBuffer),
              var mainLens = Self.intrinsics(main.sampleBuffer), var secondLens = Self.intrinsics(second.sampleBuffer)
        else { return }
        lastTime = main.timestamp.seconds

        let reach = matcher.radius + 4
        let (x, y) = (CVPixelBufferGetWidth(mainImage) / 2, CVPixelBufferGetHeight(mainImage) / 2)
        guard let mainCrop = Self.crop(mainImage, x: x - reach...x + reach, y: y - reach...y + reach) else { return }
        mainLens.cx -= Float(x - reach)
        mainLens.cy -= Float(y - reach)
        var pair = StereoPair(
            main: mainCrop, mainIntrinsics: mainLens, second: mainCrop, secondIntrinsics: secondLens, mainToSecond: mainToSecond)
        let geometry = pair.geometry
        let area = matcher.searchArea(geometry, main: mainLens, second: secondLens)
        let bounds = (x: 0...CVPixelBufferGetWidth(secondImage) - 1, y: 0...CVPixelBufferGetHeight(secondImage) - 1)
        guard area.x.overlaps(bounds.x), area.y.overlaps(bounds.y) else {
            onReading(StereoReading(result: .failure(.noMatch), geometry: geometry))
            return
        }
        let (columns, rows) = (area.x.clamped(to: bounds.x), area.y.clamped(to: bounds.y))
        guard let secondCrop = Self.crop(secondImage, x: columns, y: rows) else { return }
        secondLens.cx -= Float(columns.lowerBound)
        secondLens.cy -= Float(rows.lowerBound)
        pair.second = secondCrop
        pair.secondIntrinsics = secondLens
        // Now and then the whole range, in case it has locked on to the wrong thing.
        picturesSinceSearch += 1
        if picturesSinceSearch > 10 { (previous, picturesSinceSearch) = (nil, 0) }
        let result = matcher.match(pair, correction: correction, previous: previous)
        previous = try? result.get()
        onReading(StereoReading(result: result, geometry: geometry))
    }

    private static func intrinsics(_ buffer: CMSampleBuffer) -> Intrinsics? {
        guard let data = CMGetAttachment(
            buffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix, attachmentModeOut: nil) as? Data,
            data.count >= MemoryLayout<matrix_float3x3>.size else { return nil }
        let matrix = data.withUnsafeBytes { $0.loadUnaligned(as: matrix_float3x3.self) }
        return Intrinsics(fx: matrix.columns.0.x, fy: matrix.columns.1.y, cx: matrix.columns.2.x, cy: matrix.columns.2.y)
    }

    /// Part of a picture's brightness.
    private static func crop(_ image: CVPixelBuffer, x: ClosedRange<Int>, y: ClosedRange<Int>) -> GrayImage? {
        guard x.lowerBound >= 0, y.lowerBound >= 0, x.upperBound < CVPixelBufferGetWidth(image),
              y.upperBound < CVPixelBufferGetHeight(image) else { return nil }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        var result = GrayImage(width: x.count, height: y.count, pixels: [])
        result.pixels.reserveCapacity(x.count * y.count)
        for row in y {
            let line = UnsafeRawBufferPointer(start: base + row * rowBytes + x.lowerBound, count: x.count)
            result.pixels.append(contentsOf: line.lazy.map(Float.init))
        }
        return result
    }
}
