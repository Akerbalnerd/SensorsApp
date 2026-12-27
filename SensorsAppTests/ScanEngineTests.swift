import Foundation
import Testing
@testable import SensorsApp

/// Scans made-up objects whose exact shape is known, so the error of the result can be measured.
struct ScanEngineTests {
    @Test func everyCubeCaseClosesItsSurface() {
        for (inside, triangles) in MarchingCubes.triangles.enumerated() {
            #expect(triangles.count % 3 == 0)
            #expect(triangles.isEmpty == (inside == 0 || inside == 255))
            let crossed = Set(MarchingCubes.edges.indices.filter { index in
                let edge = MarchingCubes.edges[index]
                return (inside >> edge.corner & 1) != (inside >> (edge.corner | 1 << edge.axis) & 1)
            })
            #expect(Set(triangles) == crossed, "Case \(inside)")
        }
    }

    @Test func oneFrameOfASlantedWallIsExact() {
        let normal = SIMD3<Float>(0.5, 0.2, -1).normalized
        let wall = { (p: SIMD3<Float>) in (p - SIMD3(0, 0, 0.4)).dot(normal) }
        let frame = DepthFrame(render(wall, from: Pose()), sensor: .trueDepth)
        let volume = VoxelVolume(voxelSize: 0.002, truncation: 0.008, maxBlocks: 20_000)
        volume.integrate(frame, pose: Pose())
        let mesh = volume.mesh()
        #expect(mesh.triangleCount > 10_000)
        let worst = mesh.positions.map { abs(wall($0)) }.max() ?? 1
        #expect(worst < 0.0001)
        // Normals point toward the camera.
        #expect(mesh.normals.allSatisfy { $0.dot(normal) > 0.9 })
    }

    @Test func scanningAroundAHeadStaysAccurate() {
        var noise = Noise()
        var settings = ScanSettings.front(detail: 0.002, maxDistance: 0.6)
        settings.finishingPasses = 2
        let scanner = ScanReconstructor(settings: settings, startPose: cameraPose(0))
        for i in 0..<60 {
            var frame = render(head, from: cameraPose(i))
            for j in frame.depth.indices where frame.depth[j] > 0 {
                frame.depth[j] += noise.next() * settings.sensor.noise(at: frame.depth[j])
            }
            // No motion hint: the depth alone has to give the camera's path.
            let status = scanner.add(frame, hint: .none, elapsed: 1 / 30)
            guard case .scanning = status else { Issue.record("Frame \(i): \(status)"); return }
        }
        let drift = cameraPose(59).inverse * scanner.pose
        #expect(drift.t.length < 0.001)

        let mesh = scanner.finish()
        let errors = mesh.positions.map { abs(head($0)) }.sorted()
        #expect(mesh.triangleCount > 10_000)
        #expect(errors[errors.count / 2] < 0.0003)
        #expect(errors[errors.count * 95 / 100] < 0.0008)
    }

    @Test func losesAndFindsTheObjectAgain() {
        let scanner = ScanReconstructor(settings: .front(detail: 0.002, maxDistance: 0.6), startPose: cameraPose(0))
        for i in 0..<30 { _ = scanner.add(render(head, from: cameraPose(i)), hint: .none, elapsed: 1 / 30) }
        let hand = { (p: SIMD3<Float>) in (p - cameraPose(30).apply(SIMD3(0, 0, 0.25))).length - 0.04 }
        let status = scanner.add(render(hand, from: cameraPose(30)), hint: .none, elapsed: 1 / 30)
        guard case .lost = status else { Issue.record("Followed the wrong object: \(status)"); return }

        for _ in 0..<10 { _ = scanner.add(render(head, from: cameraPose(8)), hint: .none, elapsed: 1 / 30) }
        #expect((cameraPose(8).inverse * scanner.pose).t.length < 0.002)
    }

    @Test func looseCrumbsAreRemoved() {
        var mesh = ScanMesh()
        for i in 0..<100 { addTriangle(at: SIMD3(Float(i % 2), 0, 0), to: &mesh, shared: i > 0) }
        addTriangle(at: SIMD3(50, 0, 0), to: &mesh, shared: false)
        mesh.removeSmallPieces(below: 0.1)
        #expect(mesh.triangleCount == 100)
        #expect(mesh.positions.allSatisfy { $0.x < 10 })
    }

    // MARK: Helpers

    private func addTriangle(at p: SIMD3<Float>, to mesh: inout ScanMesh, shared: Bool) {
        let first = shared ? 0 : UInt32(mesh.positions.count)
        if !shared { mesh.positions.append(p); mesh.colors.append(SIMD4(repeating: 255)) }
        let next = UInt32(mesh.positions.count)
        mesh.positions += [p + SIMD3(1, 0, 0), p + SIMD3(0, 1, 0)]
        mesh.colors += [SIMD4(repeating: 255), SIMD4(repeating: 255)]
        mesh.indices += [first, next, next + 1]
    }

    /// Distance to a lumpy head about 20 cm tall, close to exact near the surface.
    private func head(_ p: SIMD3<Float>) -> Float {
        let radius = p.length
        let d = p / max(radius, 1e-6)
        let shape = d / SIMD3(0.075, 0.11, 0.09)
        let lumps = 0.004 * sin(d.x * 9 + 1) * sin(d.y * 8) * sin(d.z * 7 + 2)
        let toNose = d - SIMD3(0, 0, 1)
        let nose = 0.022 * exp(-18 * toNose.dot(toNose))
        return (radius - 1 / shape.length - lumps - nose) * 0.9
    }

    private func cameraPose(_ i: Int) -> Pose {
        let angle = Float(i) * 0.02
        let position = SIMD3(0.36 * sin(angle), 0.05 * sin(angle * 2), 0.36 * cos(angle))
        let forward = (-position).normalized
        let right = forward.cross(SIMD3(0, 1, 0)).normalized
        return Pose(x: right, y: forward.cross(right), z: forward, t: position)
    }

    private func render(_ distance: @escaping (SIMD3<Float>) -> Float, from pose: Pose) -> RawDepthFrame {
        let (width, height) = (320, 240)
        let camera = Intrinsics(fx: 296, fy: 296, cx: 159.5, cy: 119.5)
        var depth = [Float](repeating: 0, count: width * height)
        for v in 0..<height {
            for u in 0..<width {
                let ray = camera.ray(Float(u), Float(v))
                let direction = pose.rotate(ray) / ray.length
                var travelled: Float = 0.05
                for _ in 0..<150 {
                    let step = distance(pose.t + direction * travelled)
                    if step < 0.00002 { depth[v * width + u] = travelled / ray.length; break }
                    travelled += step * 0.8
                    if travelled > 1 { break }
                }
            }
        }
        return RawDepthFrame(width: width, height: height, intrinsics: camera, depth: depth)
    }

    /// Repeatable random numbers with a bell curve and a spread of one.
    private struct Noise {
        var state: UInt64 = 88_172_645_463_325_252

        mutating func uniform() -> Float {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Float(state >> 40) / Float(1 << 24)
        }

        mutating func next() -> Float { (0..<12).reduce(-6) { sum, _ in sum + uniform() } }
    }
}
