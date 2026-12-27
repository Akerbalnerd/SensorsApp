#if targetEnvironment(simulator)
import Foundation

/// Walks a made-up depth camera around a made-up head, because the simulator has no depth sensors.
final class SampleDepthCamera: DepthCamera, @unchecked Sendable {
    private let queue = DispatchQueue(label: "sample-depth-camera")
    private var timer: DispatchSourceTimer?
    private var frame = 0

    func start(
        wantsFrame: @escaping @Sendable () -> Bool,
        onFrame: @escaping @Sendable (CameraFrame) -> Void,
        onProblem: @escaping @Sendable (CameraProblem) -> Void
    ) {
        queue.async { [self] in
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1 / 30)
            timer.setEventHandler { [self] in
                guard wantsFrame() else { return }
                frame += 1
                let pose = SampleObject.cameraPose(frame)
                onFrame(CameraFrame(depth: SampleObject.render(SampleObject.head, from: pose),
                                    time: Double(frame) / 30, startPose: pose))
            }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
        }
    }
}

/// A shape whose exact surface is known. The tests use it to measure the scanner's error.
enum SampleObject {
    /// Distance to a lumpy head about 20 cm tall, close to exact near the surface.
    static func head(_ p: SIMD3<Float>) -> Float {
        let radius = p.length
        let d = p / max(radius, 1e-6)
        let shape = d / SIMD3(0.075, 0.11, 0.09)
        let lumps = 0.004 * sin(d.x * 9 + 1) * sin(d.y * 8) * sin(d.z * 7 + 2)
        let toNose = d - SIMD3(0, 0, 1)
        let nose = 0.022 * exp(-18 * toNose.dot(toNose))
        return (radius - 1 / shape.length - lumps - nose) * 0.9
    }

    /// A slow walk around the head with the phone held upright.
    static func cameraPose(_ frame: Int) -> Pose {
        let angle = Float(frame) * 0.02
        let position = SIMD3(0.36 * sin(angle), 0.05 * sin(angle * 2), 0.36 * cos(angle))
        let forward = (-position).normalized
        let right = forward.cross(SIMD3(0, 1, 0)).normalized
        // The image's rows run down the phone.
        return Pose(x: forward.cross(right), y: -right, z: forward, t: position)
    }

    static func render(_ distance: @escaping @Sendable (SIMD3<Float>) -> Float, from pose: Pose) -> RawDepthFrame {
        let (width, height) = (320, 240)
        let camera = Intrinsics(fx: 296, fy: 296, cx: 159.5, cy: 119.5)
        var frame = RawDepthFrame(width: width, height: height, intrinsics: camera, depth: Array(repeating: 0, count: width * height))
        frame.color = Array(repeating: SIMD4(40, 44, 52, 255), count: width * height)
        frame.depth.withUnsafeMutableBufferPointer { depth in
            frame.color.withUnsafeMutableBufferPointer { color in
                inParallel(height) { _, rows in
                    for v in rows {
                        for u in 0..<width {
                            let ray = camera.ray(Float(u), Float(v))
                            let direction = pose.rotate(ray) / ray.length
                            var travelled: Float = 0.05
                            for _ in 0..<150 {
                                let point = pose.t + direction * travelled
                                let step = distance(point)
                                if step < 0.00002 {
                                    depth[v * width + u] = travelled / ray.length
                                    let stripe: UInt8 = sin(point.y * 150) > 0 ? 30 : 0
                                    color[v * width + u] = SIMD4(200 - stripe, 150 - stripe, 120, 255)
                                    break
                                }
                                travelled += step * 0.8
                                if travelled > 1 { break }
                            }
                        }
                    }
                }
            }
        }
        return frame
    }
}
#endif
