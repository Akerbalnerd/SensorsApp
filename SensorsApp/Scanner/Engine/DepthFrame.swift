import Foundation

/// How a depth sensor behaves, which decides how its measurements are weighted.
struct SensorModel: Sendable {
    var minDepth: Float
    var maxDepth: Float
    /// Expected noise in meters is `noiseBase + noiseGrowth * depth²`.
    var noiseBase: Float
    var noiseGrowth: Float
    /// Pixels on each side used to estimate the surface direction.
    var normalRadius: Int

    static let trueDepth = SensorModel(
        minDepth: 0.15, maxDepth: 1, noiseBase: 0.0001, noiseGrowth: 0.0025, normalRadius: 3)
    static let lidar = SensorModel(
        minDepth: 0.2, maxDepth: 5, noiseBase: 0.003, noiseGrowth: 0.0015, normalRadius: 2)

    @inline(__always) func noise(at depth: Float) -> Float { noiseBase + noiseGrowth * depth * depth }
}

/// What a camera delivers: undistorted depth in meters, with color for the same pixels.
struct RawDepthFrame: Sendable {
    var width: Int
    var height: Int
    var intrinsics: Intrinsics
    /// Zero or NaN where there is no measurement.
    var depth: [Float]
    /// 0 to 1 for each pixel. Empty if the sensor gives no confidence.
    var confidence: [Float] = []
    /// Red, green, blue and an unused byte for each pixel. Empty if there is no color.
    var color: [SIMD4<UInt8>] = []
}

/// A depth frame with unreliable pixels removed and a surface direction and weight for the rest.
final class DepthFrame: @unchecked Sendable {
    let width: Int
    let height: Int
    let intrinsics: Intrinsics
    let sensor: SensorModel
    /// Zero where the measurement was rejected.
    let depth: UnsafeMutablePointer<Float>
    /// Unit vectors in camera space that point toward the camera.
    let normals: UnsafeMutablePointer<SIMD3<Float>>
    let weights: UnsafeMutablePointer<Float>
    let color: [SIMD4<UInt8>]
    let validCount: Int

    var count: Int { width * height }

    init(_ raw: RawDepthFrame, sensor: SensorModel) {
        let (width, height, camera) = (raw.width, raw.height, raw.intrinsics)
        let count = width * height
        precondition(raw.depth.count == count)
        let depth = UnsafeMutablePointer<Float>.allocate(capacity: count)
        let normals = UnsafeMutablePointer<SIMD3<Float>>.allocate(capacity: count)
        let weights = UnsafeMutablePointer<Float>.allocate(capacity: count)
        // One over depth changes linearly across a flat surface, so slopes of it give exact plane directions.
        let inverse = UnsafeMutablePointer<Float>.allocate(capacity: count)
        defer { inverse.deallocate() }
        let radius = sensor.normalRadius
        let bestNoise = sensor.noise(at: sensor.minDepth * 1.5)
        var validCounts = [Int](repeating: 0, count: 16)

        raw.depth.withUnsafeBufferPointer { source in
            inParallel(count) { _, range in
                for i in range {
                    let z = source[i]
                    // NaN fails both comparisons.
                    inverse[i] = z >= sensor.minDepth && z <= sensor.maxDepth ? 1 / z : 0
                }
            }
            raw.confidence.withUnsafeBufferPointer { confidence in
                validCounts.withUnsafeMutableBufferPointer { validCounts in
                    inParallel(height) { task, rows in
                        var valid = 0
                        for v in rows {
                            for u in 0..<width {
                                let i = v * width + u
                                depth[i] = 0
                                weights[i] = 0
                                normals[i] = .zero
                                let q = inverse[i]
                                let trust = confidence.isEmpty ? 1 : confidence[i]
                                guard q > 0, trust > 0, u >= radius, v >= radius,
                                      u < width - radius, v < height - radius else { continue }
                                let z = 1 / q

                                // Pixels beside a jump in depth mix the near and the far surface.
                                let jump = 8 * z / camera.fx
                                var isEdge = false
                                for row in -1...1 {
                                    for column in -1...1 {
                                        let other = inverse[i + row * width + column]
                                        if other > 0, abs(1 / other - z) > jump { isEdge = true }
                                    }
                                }
                                if isEdge { continue }

                                let limit = jump * Float(radius) * q * q
                                var (slopeU, slopeV, sumU, sumV) = (Float(0), Float(0), Float(0), Float(0))
                                for side in -radius...radius {
                                    for step in 1...radius {
                                        let along = i + side * width
                                        let (left, right) = (inverse[along - step], inverse[along + step])
                                        if left > 0, right > 0, abs(left - q) < limit, abs(right - q) < limit {
                                            slopeU += Float(step) * (right - left)
                                            sumU += Float(2 * step * step)
                                        }
                                        let across = i + side
                                        let (up, down) = (inverse[across - step * width], inverse[across + step * width])
                                        if up > 0, down > 0, abs(up - q) < limit, abs(down - q) < limit {
                                            slopeV += Float(step) * (down - up)
                                            sumV += Float(2 * step * step)
                                        }
                                    }
                                }
                                guard sumU > 0, sumV > 0 else { continue }
                                let ray = camera.ray(Float(u), Float(v))
                                let nx = camera.fx * slopeU / sumU
                                let ny = camera.fy * slopeV / sumV
                                let normal = -SIMD3(nx, ny, q - ray.x * nx - ray.y * ny).normalized
                                let facing = -normal.dot(ray) / ray.length
                                guard facing > 0.2 else { continue }

                                depth[i] = z
                                normals[i] = normal
                                let noise = bestNoise / max(sensor.noise(at: z), bestNoise)
                                weights[i] = trust * facing * noise
                                valid += 1
                            }
                        }
                        validCounts[task] = valid
                    }
                }
            }
        }
        self.width = width
        self.height = height
        intrinsics = camera
        self.sensor = sensor
        self.depth = depth
        self.normals = normals
        self.weights = weights
        color = raw.color
        validCount = validCounts.reduce(0, +)
    }

    deinit {
        depth.deallocate()
        normals.deallocate()
        weights.deallocate()
    }

    /// Camera-space points spread evenly over the frame.
    func points(atMost limit: Int) -> [FramePoint] {
        let step = max(1, Int((Double(validCount) / Double(limit)).squareRoot().rounded(.up)))
        var points: [FramePoint] = []
        points.reserveCapacity(validCount / (step * step) + 1)
        for v in stride(from: step / 2, to: height, by: step) {
            for u in stride(from: step / 2, to: width, by: step) {
                let i = v * width + u
                guard depth[i] > 0 else { continue }
                points.append(FramePoint(position: intrinsics.ray(Float(u), Float(v)) * depth[i], normal: normals[i]))
            }
        }
        return points
    }
}

struct FramePoint {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
}
