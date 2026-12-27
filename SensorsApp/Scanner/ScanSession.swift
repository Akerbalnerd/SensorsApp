import AVFoundation
import CoreGraphics
import Observation

/// Runs one scan, from pointing the camera to the finished file.
@MainActor
@Observable
final class ScanSession {
    enum Phase: Equatable {
        /// The camera runs, but nothing is recorded yet.
        case aiming
        case scanning
        case finishing(Double)
        case finished(SavedScan)
        case failed(String)
    }

    let sensor: ScanSensor
    private(set) var phase = Phase.aiming
    private(set) var status: ScanStatus?
    /// Distance in meters to the nearest surface in the middle of the picture.
    private(set) var distance: Float?
    /// What the camera sees, turned upright.
    private(set) var picture: CGImage?
    private(set) var pose = Pose()
    private(set) var intrinsics: Intrinsics?
    private(set) var imageWidth = 0
    private(set) var hasMesh = false
    /// Parts of the mesh that are not on screen yet. Every one comes with a new `pose`, which redraws the screen.
    @ObservationIgnored private var newChunks: [LiveMesher.Chunk: ScanMesh] = [:]

    private let camera: any DepthCamera
    private let worker: ScanWorker
    private let library: ScanLibrary
    private let scale: Float

    init(sensor: ScanSensor, settings: ScanSettings, scale: Float, library: ScanLibrary) {
        self.sensor = sensor
        self.library = library
        self.scale = scale
        worker = ScanWorker(settings: settings)
        camera = sensor.makeCamera()
    }

    func start() async {
        #if !targetEnvironment(simulator)
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            phase = .failed(CameraProblem.noPermission.message)
            return
        }
        #endif
        guard !Task.isCancelled, phase == .aiming else { return }
        let worker = worker
        camera.start(
            wantsFrame: { worker.wantsFrame },
            onFrame: { [weak self] frame in
                worker.add(frame) { update in
                    Task { @MainActor in self?.show(update) }
                }
            },
            onProblem: { [weak self] problem in
                Task { @MainActor in self?.fail(problem) }
            })
    }

    func beginScanning() {
        guard phase == .aiming else { return }
        phase = .scanning
        worker.setRecording(true)
    }

    func finish() {
        guard phase == .scanning else { return }
        phase = .finishing(0)
        camera.stop()
        let (sensor, scale, library, worker) = (sensor, scale, library, worker)
        Task {
            let result = await worker.finish(scale: scale, sensor: sensor, in: library.folder) { progress in
                Task { @MainActor in
                    if case .finishing = self.phase { self.phase = .finishing(progress) }
                }
            }
            switch result {
            case .success(let url):
                library.reload()
                if let scan = library.scans.first(where: { $0.url.lastPathComponent == url.lastPathComponent }) {
                    phase = .finished(scan)
                } else {
                    phase = .failed("The scan could not be read back after saving.")
                }
            case .failure(let problem):
                phase = .failed(problem.message)
            }
        }
    }

    func cancel() {
        camera.stop()
        worker.setRecording(false)
    }

    func takeNewChunks() -> [LiveMesher.Chunk: ScanMesh] {
        defer { newChunks = [:] }
        return newChunks
    }

    private func fail(_ problem: CameraProblem) {
        camera.stop()
        // Keep what has been scanned so far if the camera stops halfway.
        if phase == .scanning, hasMesh { finish() } else { phase = .failed(problem.message) }
    }

    private func show(_ update: ScanWorker.Update) {
        guard phase == .aiming || phase == .scanning else { return }
        distance = update.distance
        intrinsics = update.intrinsics
        imageWidth = update.width
        if let picture = update.picture { self.picture = picture }
        if !update.chunks.isEmpty {
            newChunks.merge(update.chunks) { $1 }
            hasMesh = true
        }
        if let status = update.status {
            self.status = status
            pose = update.pose
        }
    }
}

extension ScanSensor {
    var isAvailable: Bool {
        #if targetEnvironment(simulator)
        self == .front
        #else
        self == .front ? FrontDepthCamera.isAvailable : BackDepthCamera.isAvailable
        #endif
    }

    func makeCamera() -> any DepthCamera {
        #if targetEnvironment(simulator)
        SampleDepthCamera()
        #else
        self == .front ? FrontDepthCamera() : BackDepthCamera()
        #endif
    }
}

/// Does the heavy work on its own queue. Frames that arrive while it is busy are skipped.
private final class ScanWorker: @unchecked Sendable {
    struct Update: Sendable {
        /// Nil while aiming.
        var status: ScanStatus?
        var pose: Pose
        var intrinsics: Intrinsics
        var width: Int
        var distance: Float?
        var picture: CGImage?
        var chunks: [LiveMesher.Chunk: ScanMesh] = [:]
    }

    private let settings: ScanSettings
    private let queue = DispatchQueue(label: "scan-worker", qos: .userInitiated)
    private let lock = NSLock()
    private var isBusy = false
    private var isRecording = false
    private var lastAimingFrame = DispatchTime(uptimeNanoseconds: 0)

    // Only used on the queue.
    private var scanner: ScanReconstructor?
    private var mesher = LiveMesher()
    private var lastTime: TimeInterval?
    private var frameCount = 0

    init(settings: ScanSettings) { self.settings = settings }

    /// Every frame counts for a scan. For aiming, ten a second are enough.
    var wantsFrame: Bool {
        lock.withLock {
            guard !isBusy else { return false }
            return isRecording || DispatchTime.now().uptimeNanoseconds - lastAimingFrame.uptimeNanoseconds > 90_000_000
        }
    }

    func setRecording(_ on: Bool) { lock.withLock { isRecording = on } }

    func add(_ frame: CameraFrame, onUpdate: @escaping @Sendable (Update) -> Void) {
        let recording = lock.withLock {
            isBusy = true
            if !isRecording { lastAimingFrame = .now() }
            return isRecording
        }
        queue.async { [self] in
            defer { lock.withLock { isBusy = false } }
            frameCount += 1
            var update = Update(
                pose: Pose(), intrinsics: frame.depth.intrinsics, width: frame.depth.width,
                distance: frame.depth.centerDistance)
            if !recording || frameCount % 3 == 1 { update.picture = frame.depth.uprightPicture() }
            if recording {
                let scanner = scanner ?? ScanReconstructor(settings: settings, startPose: frame.startPose)
                self.scanner = scanner
                let hint: MotionHint = frame.worldPose.map { .world($0) } ?? frame.rotation.map { .rotation($0) } ?? .none
                update.status = scanner.add(frame.depth, hint: hint, elapsed: Float(frame.time - (lastTime ?? frame.time)))
                update.pose = scanner.pose
                if frameCount % 4 == 0 { update.chunks = mesher.update(from: scanner, limit: 12) }
            }
            lastTime = frame.time
            onUpdate(update)
        }
    }

    func finish(
        scale: Float, sensor: ScanSensor, in folder: URL, onProgress: @escaping @Sendable (Double) -> Void
    ) async -> Result<URL, CameraProblem> {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                var shown = 0.0
                var mesh = scanner?.finish { progress in
                    if progress - shown > 0.01 { shown = progress; onProgress(progress) }
                } ?? ScanMesh()
                scanner = nil
                mesher = LiveMesher()
                guard !mesh.isEmpty else {
                    continuation.resume(returning: .failure(.failed("Nothing was scanned. Move closer and hold still for a moment.")))
                    return
                }
                mesh.scale(by: scale)
                do {
                    let url = ScanLibrary.newFile(in: folder)
                    try ScanFile.ply(mesh, sensor: sensor, scale: scale).write(to: url, options: .atomic)
                    continuation.resume(returning: .success(url))
                } catch {
                    continuation.resume(returning: .failure(.failed("The scan could not be saved: \(error.localizedDescription)")))
                }
            }
        }
    }
}

private extension RawDepthFrame {
    /// How far away the nearer things around the center of the picture are.
    var centerDistance: Float? {
        var values: [Float] = []
        for v in stride(from: height * 3 / 8, to: height * 5 / 8, by: 4) {
            for u in stride(from: width * 3 / 8, to: width * 5 / 8, by: 4) {
                let z = depth[v * width + u]
                if z > 0, z < 10 { values.append(z) }
            }
        }
        guard values.count > 20 else { return nil }
        return values.sorted()[values.count / 4]
    }

    /// The camera's rows run down the phone, so the picture is turned a quarter to stand upright.
    func uprightPicture() -> CGImage? {
        guard color.count == width * height else { return nil }
        let step = max(1, width / 200)
        let (outWidth, outHeight) = (height / step, width / step)
        var pixels: [SIMD4<UInt8>] = []
        pixels.reserveCapacity(outWidth * outHeight)
        for y in 0..<outHeight {
            for x in 0..<outWidth { pixels.append(color[(height - 1 - x * step) * width + y * step]) }
        }
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: outWidth, height: outHeight, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: outWidth * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
