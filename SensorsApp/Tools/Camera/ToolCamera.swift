import AVFoundation
import SwiftUI

/// What a tool needs from one of the back cameras.
enum CameraJob: Sendable {
    /// The exposure the camera chooses.
    case light
    /// The average color, with the flash on.
    case pulse
    /// Only a picture to aim with.
    case aim
    /// Distance from the LiDAR.
    case lidar
}

enum CameraSample: Sendable {
    case exposure(aperture: Double, duration: Double, iso: Double, offset: Double)
    /// 0 to 255 each.
    case color(time: Double, red: Double, green: Double, blue: Double)
    /// Meters at the middle of the picture. Nil if nothing came back.
    case depth(Double?)
}

/// One back camera for the light meter, heart rate and rangefinder.
final class ToolCamera: NSObject, @unchecked Sendable {
    @MainActor let previewLayer = AVCaptureVideoPreviewLayer()

    // Everything below is only used on this queue, apart from handing the session to the preview.
    private let queue = DispatchQueue(label: "tool-camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private var device: AVCaptureDevice?
    private var timer: DispatchSourceTimer?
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
        guard let device = AVCaptureDevice.default(type, for: .video, position: .back) else {
            throw job == .lidar ? CameraProblem.noDepthSensor : CameraProblem.failed("The back camera is not available.")
        }
        do {
            try configure(device, for: job)
            self.device = device
            self.onSample = onSample
            session.startRunning()
            if job == .pulse { try turnOnFlash(device) }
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
        guard session.canAddInput(input) else { throw CameraProblem.failed("The back camera is not available.") }
        session.addInput(input)
        switch job {
        case .light:
            session.sessionPreset = .vga640x480
        case .pulse:
            session.sessionPreset = .vga640x480
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else { throw CameraProblem.failed("The back camera gives no video.") }
            session.addOutput(output)
        case .aim:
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
