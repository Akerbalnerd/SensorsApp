import AVFoundation
import SwiftUI

/// What a tool needs from a camera.
enum CameraJob: Sendable {
    /// The exposure the camera chooses.
    case light
    /// The average color, with the flash on.
    case pulse
    /// Only a picture to aim with.
    case aim
    /// Only a picture, from the front camera.
    case frontPicture
    /// Bright specks in the dark, with the longest exposure.
    case specks
    /// Distance from the LiDAR.
    case lidar
}

enum CameraSample: Sendable {
    case exposure(aperture: Double, duration: Double, iso: Double, offset: Double)
    /// 0 to 255 each.
    case color(time: Double, red: Double, green: Double, blue: Double)
    /// Meters at the middle of the picture. Nil if nothing came back.
    case depth(Double?)
    case specks(SpeckCounter.State)
}

/// One camera for the tools that need no more than that.
final class ToolCamera: NSObject, @unchecked Sendable {
    @MainActor let previewLayer = AVCaptureVideoPreviewLayer()

    // Everything below is only used on this queue, apart from handing the session to the preview.
    private let queue = DispatchQueue(label: "tool-camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private var device: AVCaptureDevice?
    private var timer: DispatchSourceTimer?
    private var isCountingSpecks = false
    private var counter: SpeckCounter?
    private var onSample: @Sendable (CameraSample) -> Void = { _ in }

    static var hasLidar: Bool { AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) != nil }

    @MainActor init(gravity: AVLayerVideoGravity = .resizeAspectFill) {
        super.init()
        previewLayer.session = session
        previewLayer.videoGravity = gravity
    }

    /// Returns the angle of view along the picture's long side in degrees, before zooming in.
    func start(_ job: CameraJob, onSample: @escaping @Sendable (CameraSample) -> Void) async throws -> Double {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraProblem.noPermission }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result { try begin(job, onSample: onSample) })
            }
        }
    }

    func stop() {
        queue.async { [self] in end() }
    }

    func setZoom(_ zoom: Double) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            device.videoZoomFactor = min(max(1, zoom), device.activeFormat.videoMaxZoomFactor)
            device.unlockForConfiguration()
        }
    }

    /// Makes the picture darker or brighter than the camera would.
    func setBrightness(stops: Float) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            let bias = min(device.maxExposureTargetBias, max(device.minExposureTargetBias, stops))
            device.setExposureTargetBias(bias, completionHandler: nil)
            device.unlockForConfiguration()
        }
    }

    /// Keeps the exposure as it is, so that the camera doesn't even out the brightness changes of a pulse.
    func lockExposure(_ isLocked: Bool) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            let exposure: AVCaptureDevice.ExposureMode = isLocked ? .locked : .continuousAutoExposure
            if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
            let balance: AVCaptureDevice.WhiteBalanceMode = isLocked ? .locked : .continuousAutoWhiteBalance
            if device.isWhiteBalanceModeSupported(balance) { device.whiteBalanceMode = balance }
            device.unlockForConfiguration()
        }
    }

    private func end() {
        timer?.cancel()
        timer = nil
        onSample = { _ in }
        isCountingSpecks = false
        counter = nil
        // This also turns the flash off.
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        session.commitConfiguration()
        device = nil
    }

    private func begin(_ job: CameraJob, onSample: @escaping @Sendable (CameraSample) -> Void) throws -> Double {
        end()
        let type: AVCaptureDevice.DeviceType = job == .lidar ? .builtInLiDARDepthCamera : .builtInWideAngleCamera
        guard let device = AVCaptureDevice.default(type, for: .video, position: job == .frontPicture ? .front : .back) else {
            throw job == .lidar ? CameraProblem.noDepthSensor : CameraProblem.failed("The camera is not available.")
        }
        do {
            try configure(device, for: job)
            self.device = device
            self.onSample = onSample
            session.startRunning()
            if job == .pulse { try turnOnFlash(device) }
            if job == .specks { try setLongExposure(device) }
            isCountingSpecks = job == .specks
        } catch {
            end()
            throw error
        }
        if job == .light { watchExposure(of: device) }
        return Double(device.activeFormat.videoFieldOfView)
    }

    private func configure(_ device: AVCaptureDevice, for job: CameraJob) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraProblem.failed("The camera is not available.") }
        session.addInput(input)
        switch job {
        case .light:
            session.sessionPreset = .vga640x480
        case .pulse:
            session.sessionPreset = .vga640x480
            try addVideoOutput(kCVPixelFormatType_32BGRA)
        case .specks:
            // Fine enough that a speck of one pixel isn't averaged away.
            session.sessionPreset = .hd1920x1080
            try addVideoOutput(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        case .aim, .frontPicture:
            session.sessionPreset = .photo
        case .lidar:
            session.sessionPreset = .inputPriority
            let output = AVCaptureDepthDataOutput()
            output.alwaysDiscardsLateDepthData = true
            output.isFilteringEnabled = false
            output.setDelegate(self, callbackQueue: queue)
            guard session.canAddOutput(output) else { throw CameraProblem.failed("The LiDAR gives no depth.") }
            session.addOutput(output)
            try chooseDepthFormat(device)
        }
    }

    private func addVideoOutput(_ format: OSType) throws {
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw CameraProblem.failed("The camera gives no video.") }
        session.addOutput(output)
    }

    /// Fixed, so that the noise stays the same, and long, so that little of the time is missed.
    private func setLongExposure(_ device: AVCaptureDevice) throws {
        guard device.isExposureModeSupported(.custom) else { throw CameraProblem.failed("This camera's exposure can't be set.") }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        let format = device.activeFormat
        let frame = CMTime(value: 1, timescale: 15)
        if format.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 15 && $0.maxFrameRate >= 15 }) {
            device.activeVideoMinFrameDuration = frame
            device.activeVideoMaxFrameDuration = frame
        }
        device.setExposureModeCustom(
            duration: CMTimeMinimum(format.maxExposureDuration, frame), iso: min(format.maxISO, max(format.minISO, 800)),
            completionHandler: nil)
    }

    /// The finest depth, and with it the smallest video, because that is only used for aiming.
    private func chooseDepthFormat(_ device: AVCaptureDevice) throws {
        var best: (format: AVCaptureDevice.Format, depth: AVCaptureDevice.Format, score: Int)?
        for format in device.formats {
            let video = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard video.width >= 1280 else { continue }
            for depth in format.supportedDepthDataFormats
            where CMFormatDescriptionGetMediaSubType(depth.formatDescription) == kCVPixelFormatType_DepthFloat32 {
                let size = CMVideoFormatDescriptionGetDimensions(depth.formatDescription)
                let score = Int(size.width) * 100_000 - Int(video.width)
                if score > best?.score ?? .min { best = (format, depth, score) }
            }
        }
        guard let best else { throw CameraProblem.failed("The LiDAR has no usable depth format.") }
        try device.lockForConfiguration()
        device.activeFormat = best.format
        device.activeDepthDataFormat = best.depth
        // Fast enough to aim, for half the work.
        if best.format.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 15 && $0.maxFrameRate >= 15 }) {
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 15)
        }
        device.unlockForConfiguration()
    }

    private func turnOnFlash(_ device: AVCaptureDevice) throws {
        guard device.hasTorch, device.isTorchAvailable else {
            throw CameraProblem.failed("The flash is not available. It may be too hot.")
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        // Half strength is enough through a finger, and stays cooler.
        try device.setTorchModeOn(level: 0.5)
        // A little darker than usual, so that the red doesn't reach the top of the scale.
        device.setExposureTargetBias(max(-1, device.minExposureTargetBias), completionHandler: nil)
    }

    private func watchExposure(of device: AVCaptureDevice) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.2)
        timer.setEventHandler { [weak self] in
            self?.onSample(.exposure(
                aperture: Double(device.lensAperture), duration: device.exposureDuration.seconds,
                iso: Double(device.iso), offset: Double(device.exposureTargetOffset)))
        }
        timer.resume()
        self.timer = timer
    }
}

extension ToolCamera: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let image = CMSampleBufferGetImageBuffer(buffer) else { return }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        if CVPixelBufferIsPlanar(image) {
            countSpecks(image, at: CMSampleBufferGetPresentationTimeStamp(buffer).seconds)
            return
        }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(image)
        var (red, green, blue, count) = (0, 0, 0, 0)
        for y in stride(from: 0, to: CVPixelBufferGetHeight(image), by: 4) {
            for x in stride(from: 0, to: CVPixelBufferGetWidth(image), by: 4) {
                let pixel = base.load(fromByteOffset: y * rowBytes + x * 4, as: SIMD4<UInt8>.self)
                blue += Int(pixel.x); green += Int(pixel.y); red += Int(pixel.z); count += 1
            }
        }
        guard count > 0 else { return }
        onSample(.color(
            time: CMSampleBufferGetPresentationTimeStamp(buffer).seconds, red: Double(red) / Double(count),
            green: Double(green) / Double(count), blue: Double(blue) / Double(count)))
    }

    /// Uses the first plane, which is the brightness.
    private func countSpecks(_ image: CVPixelBuffer, at time: Double) {
        guard isCountingSpecks, let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return }
        let (width, height) = (CVPixelBufferGetWidthOfPlane(image, 0), CVPixelBufferGetHeightOfPlane(image, 0))
        if counter?.width != width || counter?.height != height { counter = SpeckCounter(width: width, height: height) }
        counter?.add(
            base.assumingMemoryBound(to: UInt8.self), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(image, 0), at: time)
        if let state = counter?.state { onSample(.specks(state)) }
    }
}

extension ToolCamera: AVCaptureDepthDataOutputDelegate {
    func depthDataOutput(
        _ output: AVCaptureDepthDataOutput, didOutput data: AVDepthData, timestamp: CMTime, connection: AVCaptureConnection
    ) {
        let data = data.depthDataType == kCVPixelFormatType_DepthFloat32
            ? data : data.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let map = data.depthDataMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(map)
        let (x, y) = (CVPixelBufferGetWidth(map) / 2, CVPixelBufferGetHeight(map) / 2)
        var values: [Float] = []
        for row in y - 3...y + 3 {
            for column in x - 3...x + 3 {
                let depth = base.load(fromByteOffset: row * rowBytes + column * 4, as: Float.self)
                if depth.isFinite, depth > 0 { values.append(depth) }
            }
        }
        values.sort()
        onSample(.depth(values.count > 10 ? Double(values[values.count / 2]) : nil))
    }
}

/// Shows what a camera sees.
struct CameraPreview: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> LayerView { LayerView() }

    func updateUIView(_ view: LayerView, context: Context) { view.show(layer) }

    final class LayerView: UIView {
        private var shown: CALayer?

        func show(_ layer: CALayer) {
            guard shown !== layer else { return }
            shown?.removeFromSuperlayer()
            shown = layer
            self.layer.addSublayer(layer)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shown?.frame = bounds
            CATransaction.commit()
        }
    }
}
