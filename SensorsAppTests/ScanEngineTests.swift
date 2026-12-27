import Foundation
import Testing
@testable import SensorsApp

/// Scans made-up objects whose exact shape is known, so the error of the result can be measured.
struct ScanEngineTests {
    private typealias Sample = SampleObject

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
        let wall = { @Sendable (p: SIMD3<Float>) in (p - SIMD3(0, 0, 0.4)).dot(normal) }
        let frame = DepthFrame(Sample.render(wall, from: Pose()), sensor: .trueDepth)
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
        let scanner = ScanReconstructor(settings: settings, startPose: Sample.cameraPose(0))
        for i in 0..<60 {
            var frame = Sample.render(Sample.head, from: Sample.cameraPose(i))
            for j in frame.depth.indices where frame.depth[j] > 0 {
                frame.depth[j] += noise.next() * settings.sensor.noise(at: frame.depth[j])
            }
            // No motion hint: the depth alone has to give the camera's path.
            let status = scanner.add(frame, hint: .none, elapsed: 1 / 30)
            #expect(status == .scanning, "Frame \(i)")
        }
        let drift = Sample.cameraPose(59).inverse * scanner.pose
        #expect(drift.t.length < 0.001)

        let mesh = scanner.finish()
        let errors = mesh.positions.map { abs(Sample.head($0)) }.sorted()
        #expect(mesh.triangleCount > 10_000)
        #expect(errors[errors.count / 2] < 0.0003)
        #expect(errors[errors.count * 95 / 100] < 0.0008)
    }

    @Test func losesAndFindsTheObjectAgain() {
        let scanner = ScanReconstructor(settings: .front(detail: 0.002, maxDistance: 0.6), startPose: Sample.cameraPose(0))
        for i in 0..<30 { _ = scanner.add(Sample.render(Sample.head, from: Sample.cameraPose(i)), hint: .none, elapsed: 1 / 30) }
        let hand = { @Sendable (p: SIMD3<Float>) in (p - Sample.cameraPose(30).apply(SIMD3(0, 0, 0.25))).length - 0.04 }
        let status = scanner.add(Sample.render(hand, from: Sample.cameraPose(30)), hint: .none, elapsed: 1 / 30)
        #expect(status == .lost, "Followed the wrong object")

        for _ in 0..<10 { _ = scanner.add(Sample.render(Sample.head, from: Sample.cameraPose(8)), hint: .none, elapsed: 1 / 30) }
        #expect((Sample.cameraPose(8).inverse * scanner.pose).t.length < 0.002)
    }

    @Test func looseCrumbsAreRemoved() {
        var mesh = ScanMesh()
        for i in 0..<100 { addTriangle(at: SIMD3(Float(i % 2), 0, 0), to: &mesh, shared: i > 0) }
        addTriangle(at: SIMD3(50, 0, 0), to: &mesh, shared: false)
        mesh.removeSmallPieces(below: 0.1)
        #expect(mesh.triangleCount == 100)
        #expect(mesh.positions.allSatisfy { $0.x < 10 })
    }

    @Test func lensCorrectionStraightensABentWall() {
        // A lens that pushes things outward by up to 4%, looking at a slanted wall.
        let camera = Intrinsics(fx: 296, fy: 296, cx: 159.5, cy: 119.5)
        let table = (0...40).map { 0.04 * pow(Float($0) / 40, 2) }
        let correction = LensCorrection(table: table, width: 320, height: 240, centerX: 159.5, centerY: 119.5)
        func wall(_ u: Float, _ v: Float) -> Float { 1 / (2.5 + 1.5 * (u - camera.cx) / camera.fx) }

        // The bent image: each real pixel shows what an ideal camera sees nearer to the center.
        let farthest = Float(199.38)
        var bent = [Float](repeating: 0, count: 320 * 240)
        for v in 0..<240 {
            for u in 0..<320 {
                let (dx, dy) = (Float(u) - 159.5, Float(v) - 119.5)
                var shrink: Float = 1
                for _ in 0..<20 {
                    let radius = (dx * dx + dy * dy).squareRoot() * shrink / farthest
                    shrink = 1 / (1 + 0.04 * radius * radius)
                }
                bent[v * 320 + u] = wall(159.5 + dx * shrink, 119.5 + dy * shrink)
            }
        }
        let straight = correction.straighten { x, y in bent[y * 320 + x] }
        var worst: Float = 0
        for v in 20..<220 {
            for u in 20..<300 { worst = max(worst, abs(straight[v * 320 + u] - wall(Float(u), Float(v)))) }
        }
        #expect(worst < 0.00005)
    }

    @Test func scanFilesKeepTheirContents() throws {
        var mesh = ScanMesh()
        for i in 0..<3 { addTriangle(at: SIMD3(Float(i), 0.25, 0), to: &mesh, shared: false) }
        mesh.computeNormals()
        let data = ScanFile.ply(mesh, sensor: .back, scale: 1.015)
        let (header, copy) = try ScanFile.readPLY(data)
        #expect(header == ScanFile.Header(sensor: .back, scale: 1.015, vertexCount: 9, triangleCount: 3))
        #expect(zip(copy.positions, mesh.positions).allSatisfy { ($0 - $1).length < 1e-6 })
        #expect(copy.indices == mesh.indices)
        #expect(copy.colors == mesh.colors)
        #expect(throws: ScanFileError.self) { try ScanFile.readPLY(data.dropLast()) }
        #expect(ScanFile.stl(mesh).count == 84 + 3 * 50)
    }

    @Test func liveMeshMatchesTheWholeMesh() {
        let scanner = ScanReconstructor(settings: .front(detail: 0.002, maxDistance: 0.6), startPose: Sample.cameraPose(0))
        let mesher = LiveMesher()
        var chunks: [LiveMesher.Chunk: ScanMesh] = [:]
        for i in 0..<8 {
            _ = scanner.add(Sample.render(Sample.head, from: Sample.cameraPose(i)), hint: .none, elapsed: 1 / 30)
            chunks.merge(mesher.update(from: scanner, limit: 5)) { $1 }
        }
        while case let update = mesher.update(from: scanner, limit: 5), !update.isEmpty { chunks.merge(update) { $1 } }
        let whole = scanner.volume.mesh(minWeight: Int(VoxelVolume.fullWeight * 0.35))
        #expect(chunks.values.reduce(0) { $0 + $1.triangleCount } == whole.triangleCount)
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
