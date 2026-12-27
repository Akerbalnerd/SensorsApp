import Foundation

/// How sure we are about where the camera should be before looking at the depth.
struct PosePrior {
    var pose: Pose
    /// Expected error in radians and meters.
    var rotationError: Float
    var positionError: Float
}

struct Alignment {
    var pose: Pose
    /// Share of the frame that falls on surfaces already scanned.
    var overlap: Float
    /// Share of that part which agrees with the scan.
    var agreement: Float
    /// Typical distance in meters between the frame and the scan.
    var error: Float
}

/// Finds the camera pose for a depth frame.
enum FrameAligner {
    /// Moves the pose until the frame's points lie on the scanned surface.
    ///
    /// Comparing with everything scanned so far, rather than with the previous frame, stops small errors
    /// from adding up. It only works from within a few voxels of the right pose.
    static func align(
        _ points: [FramePoint], to volume: VoxelVolume, from start: Pose, prior: PosePrior, sensor: SensorModel,
        iterations: Int = 12
    ) -> Alignment {
        var pose = start
        let coarse = points.count > 4000 ? stride(from: 0, to: points.count, by: points.count / 2500).map { points[$0] } : points
        for iteration in 0..<iterations {
            // A quarter of the work goes a long way while the pose is still rough.
            let isRough = iteration < iterations / 2
            let step = improve(pose, isRough ? coarse : points, volume, prior, sensor, tightness: isRough ? 6 : 3)
            guard let step else { break }
            pose = step.pose
            if !isRough, step.change < 2e-6 { break }
        }
        return check(points, pose, volume, sensor)
    }

    /// Measures how well a pose fits without changing it.
    static func check(_ points: [FramePoint], _ pose: Pose, _ volume: VoxelVolume, _ sensor: SensorModel) -> Alignment {
        var totals = [SIMD3<Float>](repeating: .zero, count: 16)
        totals.withUnsafeMutableBufferPointer { totals in
            inParallel(points.count) { task, range in
                var sum = SIMD3<Float>.zero
                for i in range {
                    let point = points[i]
                    let world = pose.apply(point.position)
                    guard volume.blockIndex(SIMD3<Int32>((world / (volume.voxelSize * 8)).rounded(.down))) >= 0 else { continue }
                    sum.x += 1
                    guard let sample = volume.sample(world) else { continue }
                    let limit = 3 * sensor.noise(at: point.position.z) + volume.voxelSize * 0.5
                    if abs(sample.distance) < limit, sample.gradient.dot(pose.rotate(point.normal)) > 0.5 * sample.gradient.length {
                        sum.y += 1
                        sum.z += abs(sample.distance)
                    }
                }
                totals[task] = sum
            }
        }
        let sum = totals.reduce(.zero, +)
        return Alignment(
            pose: pose,
            overlap: sum.x / Float(max(points.count, 1)),
            agreement: sum.x > 0 ? sum.y / sum.x : 0,
            error: sum.y > 0 ? sum.z / sum.y : 0
        )
    }

    private static func improve(
        _ pose: Pose, _ points: [FramePoint], _ volume: VoxelVolume, _ prior: PosePrior, _ sensor: SensorModel,
        tightness: Float
    ) -> (pose: Pose, change: Float)? {
        guard !points.isEmpty else { return nil }
        let center = pose.apply(points.reduce(SIMD3<Float>.zero) { $0 + $1.position } / Float(points.count))
        var solvers = [MotionSolver](repeating: MotionSolver(), count: 16)
        solvers.withUnsafeMutableBufferPointer { solvers in
            inParallel(points.count) { task, range in
                var solver = MotionSolver()
                for i in range {
                    let point = points[i]
                    let world = pose.apply(point.position)
                    guard let sample = volume.sample(world) else { continue }
                    guard sample.gradient.dot(pose.rotate(point.normal)) > 0.5 * sample.gradient.length else { continue }
                    let noise = sensor.noise(at: point.position.z)
                    // Points far from the surface are outliers and count for less, then for nothing.
                    let limit = tightness * noise + volume.voxelSize
                    let ratio = sample.distance / limit
                    guard abs(ratio) < 1 else { continue }
                    let robust = (1 - ratio * ratio) * (1 - ratio * ratio)
                    solver.add(lever: world - center, direction: sample.gradient, distance: sample.distance,
                               weight: robust / (noise * noise))
                }
                solvers[task] = solver
            }
        }
        return finish(solvers, pose, center, prior, points: points.count)
    }

    /// Lines a frame up with another frame. Less exact than aligning to the scan, but it works from
    /// several centimeters away.
    static func align(
        _ points: [FramePoint], to target: DepthFrame, at targetPose: Pose, from start: Pose, prior: PosePrior,
        sensor: SensorModel, reach: Float, iterations: Int = 10
    ) -> Pose {
        var pose = start
        let toTarget = targetPose.inverse
        let camera = target.intrinsics
        for iteration in 0..<iterations {
            let limit = max(reach * (1 - Float(iteration) / Float(iterations)), reach * 0.15)
            let center = pose.apply(points.reduce(SIMD3<Float>.zero) { $0 + $1.position } / Float(max(points.count, 1)))
            var solvers = [MotionSolver](repeating: MotionSolver(), count: 16)
            solvers.withUnsafeMutableBufferPointer { solvers in
                inParallel(points.count) { task, range in
                    var solver = MotionSolver()
                    for i in range {
                        let world = pose.apply(points[i].position)
                        let p = toTarget.apply(world)
                        guard p.z > 0.05 else { continue }
                        let u = camera.fx * p.x / p.z + camera.cx + 0.5
                        let v = camera.fy * p.y / p.z + camera.cy + 0.5
                        guard u >= 0, v >= 0, u < Float(target.width), v < Float(target.height) else { continue }
                        let pixel = Int(v) * target.width + Int(u)
                        let depth = target.depth[pixel]
                        guard depth > 0 else { continue }
                        let normal = target.normals[pixel]
                        let measured = camera.ray(Float(Int(u)), Float(Int(v))) * depth
                        guard (p - measured).length < limit else { continue }
                        let direction = targetPose.rotate(normal)
                        guard direction.dot(pose.rotate(points[i].normal)) > 0.7 else { continue }
                        let noise = sensor.noise(at: depth) + limit * 0.1
                        solver.add(lever: world - center, direction: direction, distance: normal.dot(p - measured),
                                   weight: 1 / (noise * noise))
                    }
                    solvers[task] = solver
                }
            }
            guard let step = finish(solvers, pose, center, prior, points: points.count) else { break }
            pose = step.pose
            if step.change < 1e-5 { break }
        }
        return pose
    }

    private static func finish(
        _ solvers: [MotionSolver], _ pose: Pose, _ center: SIMD3<Float>, _ prior: PosePrior, points: Int
    ) -> (pose: Pose, change: Float)? {
        var solver = solvers.dropFirst().reduce(into: solvers[0]) { $0.add($1) }
        let expected = prior.pose * pose.inverse
        // Neighboring depth pixels share their errors, so many points are worth fewer independent ones.
        let share = Float(points) / 200
        solver.addExpected(
            rotation: expected.rotationVector, translation: expected.apply(center) - center,
            rotationWeight: share / (prior.rotationError * prior.rotationError),
            translationWeight: share / (prior.positionError * prior.positionError))
        guard let step = solver.solve() else { return nil }
        // Rotate about the center point, then move.
        var move = Pose(rotation: step.rotation)
        move.t = center + step.translation - move.rotate(center)
        return (move * pose, step.rotation.length * 0.3 + step.translation.length)
    }
}
