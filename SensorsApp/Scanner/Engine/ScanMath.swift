import Foundation

// The engine has no Apple-only imports, so its accuracy can be measured on any machine with a Swift compiler.

extension SIMD3 where Scalar == Float {
    @inline(__always) func dot(_ other: Self) -> Float { x * other.x + y * other.y + z * other.z }

    @inline(__always) func cross(_ other: Self) -> Self {
        Self(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x)
    }

    @inline(__always) var length: Float { dot(self).squareRoot() }

    @inline(__always) var normalized: Self {
        let length = length
        return length > 0 ? self / length : self
    }
}

/// A rigid transform. Camera poses map camera space (x right, y down, z forward, meters) to world space (y up).
struct Pose: Sendable {
    var x = SIMD3<Float>(1, 0, 0)
    var y = SIMD3<Float>(0, 1, 0)
    var z = SIMD3<Float>(0, 0, 1)
    var t = SIMD3<Float>(0, 0, 0)

    @inline(__always) func rotate(_ v: SIMD3<Float>) -> SIMD3<Float> { x * v.x + y * v.y + z * v.z }
    @inline(__always) func apply(_ p: SIMD3<Float>) -> SIMD3<Float> { rotate(p) + t }

    var inverse: Pose {
        var result = Pose(
            x: SIMD3(x.x, y.x, z.x),
            y: SIMD3(x.y, y.y, z.y),
            z: SIMD3(x.z, y.z, z.z)
        )
        result.t = -result.rotate(t)
        return result
    }

    static func * (a: Pose, b: Pose) -> Pose {
        Pose(x: a.rotate(b.x), y: a.rotate(b.y), z: a.rotate(b.z), t: a.apply(b.t)).orthonormalized
    }

    /// Removes the rounding errors that build up over thousands of multiplications.
    private var orthonormalized: Pose {
        let newX = x.normalized
        let newY = (y - newX * newX.dot(y)).normalized
        return Pose(x: newX, y: newY, z: newX.cross(newY), t: t)
    }

    init(
        x: SIMD3<Float> = SIMD3(1, 0, 0), y: SIMD3<Float> = SIMD3(0, 1, 0),
        z: SIMD3<Float> = SIMD3(0, 0, 1), t: SIMD3<Float> = .zero
    ) {
        (self.x, self.y, self.z, self.t) = (x, y, z, t)
    }

    /// A rotation given as an axis multiplied by an angle in radians.
    init(rotation: SIMD3<Float>, t: SIMD3<Float> = .zero) {
        let angle = rotation.length
        guard angle > 1e-9 else { self.init(t: t); return }
        let axis = rotation / angle
        func turn(_ v: SIMD3<Float>) -> SIMD3<Float> {
            v * cos(angle) + axis.cross(v) * sin(angle) + axis * axis.dot(v) * (1 - cos(angle))
        }
        self.init(x: turn(SIMD3(1, 0, 0)), y: turn(SIMD3(0, 1, 0)), z: turn(SIMD3(0, 0, 1)), t: t)
    }

    /// The rotation as an axis multiplied by an angle in radians.
    var rotationVector: SIMD3<Float> {
        let twiceSine = SIMD3(y.z - z.y, z.x - x.z, x.y - y.x)
        let sine = twiceSine.length / 2
        let angle = atan2(sine, (x.x + y.y + z.z - 1) / 2)
        return sine > 1e-7 ? twiceSine * (angle / (2 * sine)) : twiceSine / 2
    }
}

/// A pinhole camera. Pixel centers are at whole numbers.
struct Intrinsics: Sendable {
    var fx, fy, cx, cy: Float

    /// Rescales a camera described at one image size to another image size.
    func scaled(fromWidth: Float, height fromHeight: Float, toWidth: Int, height toHeight: Int) -> Intrinsics {
        let sx = Float(toWidth) / fromWidth
        let sy = Float(toHeight) / fromHeight
        return Intrinsics(fx: fx * sx, fy: fy * sy, cx: (cx + 0.5) * sx - 0.5, cy: (cy + 0.5) * sy - 0.5)
    }

    /// The point one meter in front of the camera that this pixel sees.
    @inline(__always) func ray(_ u: Float, _ v: Float) -> SIMD3<Float> {
        SIMD3((u - cx) / fx, (v - cy) / fy, 1)
    }
}

/// Weighted least squares for a small rotation and translation about a center point.
struct MotionSolver {
    private var matrix = [Double](repeating: 0, count: 36)
    private var vector = [Double](repeating: 0, count: 6)

    /// Adds a measured `distance` that should become zero when the point moves along `direction`.
    @inline(__always)
    mutating func add(lever: SIMD3<Float>, direction: SIMD3<Float>, distance: Float, weight: Float) {
        let turn = lever.cross(direction)
        let row = (turn.x, turn.y, turn.z, direction.x, direction.y, direction.z)
        withUnsafeBytes(of: row) { bytes in
            let row = bytes.bindMemory(to: Float.self)
            matrix.withUnsafeMutableBufferPointer { matrix in
                vector.withUnsafeMutableBufferPointer { vector in
                    for i in 0..<6 {
                        let scaled = weight * row[i]
                        vector[i] -= Double(scaled * distance)
                        for j in i..<6 { matrix[i * 6 + j] += Double(scaled * row[j]) }
                    }
                }
            }
        }
    }

    mutating func add(_ other: MotionSolver) {
        for i in 0..<36 { matrix[i] += other.matrix[i] }
        for i in 0..<6 { vector[i] += other.vector[i] }
    }

    /// Pulls the solution toward an expected motion. It decides the directions the depth can't see,
    /// such as sliding along a flat wall.
    mutating func addExpected(rotation: SIMD3<Float>, translation: SIMD3<Float>, rotationWeight: Float, translationWeight: Float) {
        for i in 0..<3 {
            matrix[i * 7] += Double(rotationWeight)
            matrix[(i + 3) * 7] += Double(translationWeight)
            vector[i] += Double(rotationWeight * rotation[i])
            vector[i + 3] += Double(translationWeight * translation[i])
        }
    }

    func solve() -> (rotation: SIMD3<Float>, translation: SIMD3<Float>)? {
        var l = [Double](repeating: 0, count: 36)
        for i in 0..<6 {
            for j in 0...i {
                var sum = matrix[j * 6 + i]
                for k in 0..<j { sum -= l[i * 6 + k] * l[j * 6 + k] }
                if i == j {
                    guard sum > 1e-12 else { return nil }
                    l[i * 7] = sum.squareRoot()
                } else {
                    l[i * 6 + j] = sum / l[j * 7]
                }
            }
        }
        var x = vector
        for i in 0..<6 {
            for k in 0..<i { x[i] -= l[i * 6 + k] * x[k] }
            x[i] /= l[i * 7]
        }
        for i in (0..<6).reversed() {
            for k in (i + 1)..<6 { x[i] -= l[k * 6 + i] * x[k] }
            x[i] /= l[i * 7]
        }
        let f = x.map(Float.init)
        return (SIMD3(f[0], f[1], f[2]), SIMD3(f[3], f[4], f[5]))
    }
}

/// Runs `body` on all cores, giving each call a range of indices. Calls must not write to the same memory.
func inParallel(_ count: Int, tasks: Int = 16, _ body: (_ task: Int, _ range: Range<Int>) -> Void) {
    guard count > 0 else { return }
    let tasks = min(tasks, count)
    withoutActuallyEscaping(body) { body in
        let work = ParallelWork(run: body)
        DispatchQueue.concurrentPerform(iterations: tasks) { task in
            work.run(task, (count * task / tasks)..<(count * (task + 1) / tasks))
        }
    }
}

private struct ParallelWork: @unchecked Sendable {
    let run: (Int, Range<Int>) -> Void
}
