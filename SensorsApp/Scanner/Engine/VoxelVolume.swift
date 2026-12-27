import Foundation

/// One cell of the volume, 8 bytes.
struct Voxel {
    /// Signed distance to the surface as a share of the truncation distance. Positive is in front of the surface.
    var distance: Int16 = 0
    var weight: UInt16 = 0
    var red: UInt8 = 0
    var green: UInt8 = 0
    var blue: UInt8 = 0
    var colorWeight: UInt8 = 0

    static let one: Float = 32767
}

/// Averages depth frames into a signed distance field, stored only near surfaces.
///
/// Space is split into blocks of 8 × 8 × 8 voxels, found through a hash table. Averaging many frames is what
/// makes a scan more accurate than a single depth image.
final class VoxelVolume: @unchecked Sendable {
    static let side = 8
    static let voxelsPerBlock = 512
    /// The weight a perfect measurement adds to a voxel.
    static let fullWeight: Float = 64

    let voxelSize: Float
    let truncation: Float
    let maxBlocks: Int
    /// True once a frame needed more memory than allowed.
    private(set) var isFull = false
    private(set) var blockCoordinates: [SIMD3<Int32>] = []

    var blockCount: Int { blockCoordinates.count }

    private static let blocksPerPage = 1024
    private var pages: [UnsafeMutablePointer<Voxel>] = []
    private var pageTable: UnsafeMutablePointer<UnsafeMutablePointer<Voxel>>
    private var keys: UnsafeMutablePointer<UInt64>
    private var values: UnsafeMutablePointer<Int32>
    private var tableMask: Int
    /// The frame that last touched each block, so that a block is listed once per frame.
    private var lastFrame: [Int32] = []
    private var frameNumber: Int32 = 0

    init(voxelSize: Float, truncation: Float, maxBlocks: Int) {
        self.voxelSize = voxelSize
        self.truncation = truncation
        self.maxBlocks = maxBlocks
        var capacity = 1024
        while capacity < maxBlocks * 2 { capacity *= 2 }
        tableMask = capacity - 1
        keys = .allocate(capacity: capacity)
        keys.initialize(repeating: 0, count: capacity)
        values = .allocate(capacity: capacity)
        values.initialize(repeating: -1, count: capacity)
        pageTable = .allocate(capacity: maxBlocks / Self.blocksPerPage + 1)
    }

    deinit {
        pages.forEach { $0.deallocate() }
        pageTable.deallocate()
        keys.deallocate()
        values.deallocate()
    }

    // MARK: Blocks

    @inline(__always)
    private static func key(_ b: SIMD3<Int32>) -> UInt64 {
        let mask: UInt64 = 0x1F_FFFF
        return 1 << 63 | (UInt64(bitPattern: Int64(b.x)) & mask) << 42
            | (UInt64(bitPattern: Int64(b.y)) & mask) << 21 | (UInt64(bitPattern: Int64(b.z)) & mask)
    }

    @inline(__always)
    private func slot(of key: UInt64) -> Int {
        var hash = key &* 0x9E37_79B9_7F4A_7C15
        hash ^= hash >> 32
        var slot = Int(truncatingIfNeeded: hash) & tableMask
        while keys[slot] != 0, keys[slot] != key { slot = (slot + 1) & tableMask }
        return slot
    }

    /// The index of a block, or -1 if it holds no data.
    @inline(__always)
    func blockIndex(_ coordinate: SIMD3<Int32>) -> Int32 {
        values[slot(of: Self.key(coordinate))]
    }

    @inline(__always)
    func voxels(_ block: Int32) -> UnsafeMutablePointer<Voxel> {
        pageTable[Int(block) / Self.blocksPerPage] + (Int(block) % Self.blocksPerPage) * Self.voxelsPerBlock
    }

    private func addBlock(_ coordinate: SIMD3<Int32>) -> Int32 {
        let key = Self.key(coordinate)
        let slot = slot(of: key)
        if values[slot] >= 0 { return values[slot] }
        guard blockCount < maxBlocks else { isFull = true; return -1 }
        let index = blockCount
        if index % Self.blocksPerPage == 0 {
            let size = Self.blocksPerPage * Self.voxelsPerBlock
            let page = UnsafeMutablePointer<Voxel>.allocate(capacity: size)
            page.initialize(repeating: Voxel(), count: size)
            pageTable[pages.count] = page
            pages.append(page)
        }
        keys[slot] = key
        values[slot] = Int32(index)
        blockCoordinates.append(coordinate)
        lastFrame.append(-1)
        return Int32(index)
    }

    /// Adds the blocks around every measured point and returns the ones this frame touches.
    private func touchBlocks(_ frame: DepthFrame, _ pose: Pose) -> [Int32] {
        frameNumber += 1
        var touched: [Int32] = []
        let blockSize = voxelSize * Float(Self.side)
        let camera = frame.intrinsics
        var previous = SIMD3<Int32>(repeating: .max)
        // A block covers many pixels, so every second pixel finds them all.
        for v in stride(from: 0, to: frame.height, by: 2) {
            for u in stride(from: 0, to: frame.width, by: 2) {
                let depth = frame.depth[v * frame.width + u]
                guard depth > 0 else { continue }
                let ray = camera.ray(Float(u), Float(v))
                let step = pose.rotate(ray)
                let steps = Int((2 * truncation * ray.length / (blockSize * 0.5)).rounded(.up))
                for i in 0...steps {
                    let z = depth - truncation + 2 * truncation * Float(i) / Float(steps)
                    let coordinate = SIMD3<Int32>(((pose.t + step * z) / blockSize).rounded(.down))
                    if coordinate == previous { continue }
                    previous = coordinate
                    let index = addBlock(coordinate)
                    if index >= 0, lastFrame[Int(index)] != frameNumber {
                        lastFrame[Int(index)] = frameNumber
                        touched.append(index)
                    }
                }
            }
        }
        return touched
    }

    // MARK: Fusing

    /// Averages a frame into the volume and returns the blocks that changed.
    @discardableResult
    func integrate(_ frame: DepthFrame, pose: Pose, weight frameWeight: Float = 1) -> [Int32] {
        let touched = touchBlocks(frame, pose)
        let toCamera = pose.inverse
        let camera = frame.intrinsics
        let (width, height) = (frame.width, frame.height)
        let depths = frame.depth
        let hasColor = !frame.color.isEmpty
        let stepX = toCamera.x * voxelSize

        frame.color.withUnsafeBufferPointer { color in
            inParallel(touched.count, tasks: 64) { _, range in
                for i in range {
                    let block = touched[i]
                    let voxels = voxels(block)
                    let origin = SIMD3<Float>(blockCoordinates[Int(block)] &* 8)
                    for z in 0..<8 {
                        for y in 0..<8 {
                            var p = toCamera.apply((origin + SIMD3(0, Float(y), Float(z))) * voxelSize)
                            for x in 0..<8 {
                                defer { p += stepX }
                                guard p.z > 0.05 else { continue }
                                let u = camera.fx * p.x / p.z + camera.cx
                                let v = camera.fy * p.y / p.z + camera.cy
                                guard u >= 0, v >= 0, u < Float(width - 1), v < Float(height - 1) else { continue }
                                let (left, top) = (Int(u), Int(v))
                                let nearest = Int(v + 0.5) * width + Int(u + 0.5)
                                guard depths[nearest] > 0 else { continue }

                                // Distance to the plane through the measured point, not along the view direction,
                                // so that slanted surfaces stay in the right place.
                                let ray = SIMD3(p.x / p.z, p.y / p.z, 1)
                                let slant = -frame.normals[nearest].dot(ray)
                                guard slant > 0.05 else { continue }
                                let corner = top * width + left
                                let (a, b) = (depths[corner], depths[corner + 1])
                                let (c, d) = (depths[corner + width], depths[corner + width + 1])
                                let depth: Float
                                if a > 0, b > 0, c > 0, d > 0 {
                                    let (fu, fv) = (u - Float(left), v - Float(top))
                                    depth = (a * (1 - fu) + b * fu) * (1 - fv) + (c * (1 - fu) + d * fu) * fv
                                } else {
                                    // At the rim of the frame or of a hole, follow the surface from the nearest pixel.
                                    let pixelRay = camera.ray(Float(Int(u + 0.5)), Float(Int(v + 0.5)))
                                    depth = depths[nearest] * frame.normals[nearest].dot(pixelRay) / -slant
                                }
                                let distance = (depth - p.z) * slant / truncation
                                guard distance > -1 else { continue }
                                let value = min(distance, 1)

                                var share = frame.weights[nearest] * frameWeight
                                // The deeper a voxel is behind the surface, the more likely it belongs to the other
                                // side of something thin or rounded, which this frame can't see. Within the noise
                                // both sides must count equally, or the surface would shift.
                                let margin = min(frame.sensor.noise(at: depth) / truncation, 0.7)
                                if distance < -margin {
                                    let near = (1 + distance) / (1 - margin)
                                    share *= near * near * near
                                }
                                let added = (share * Self.fullWeight).rounded()
                                guard added >= 1 else { continue }
                                let voxel = voxels + (z * 64 + y * 8 + x)
                                let old = Float(voxel.pointee.weight)
                                let mean = (Float(voxel.pointee.distance) * old + value * Voxel.one * added) / (old + added)
                                voxel.pointee.distance = Int16(mean.rounded())
                                voxel.pointee.weight = UInt16(min(old + added, 65535))

                                if hasColor, abs(value) < 0.5 {
                                    let seen = Float(voxel.pointee.colorWeight)
                                    let new = color[nearest]
                                    func blend(_ old: UInt8, _ new: UInt8) -> UInt8 {
                                        UInt8((Float(old) * seen + Float(new)) / (seen + 1) + 0.5)
                                    }
                                    voxel.pointee.red = blend(voxel.pointee.red, new.x)
                                    voxel.pointee.green = blend(voxel.pointee.green, new.y)
                                    voxel.pointee.blue = blend(voxel.pointee.blue, new.z)
                                    voxel.pointee.colorWeight = UInt8(min(seen + 1, 60))
                                }
                            }
                        }
                    }
                }
            }
        }
        return touched
    }

    // MARK: Reading

    /// The signed distance in meters at a world point and the direction in which it grows, or nil if the
    /// point is not next to a scanned surface.
    @inline(__always)
    func sample(_ point: SIMD3<Float>) -> (distance: Float, gradient: SIMD3<Float>)? {
        let g = point / voxelSize
        let base = g.rounded(.down)
        let f = g - base
        let cell = SIMD3<Int32>(base)
        let block = cell &>> 3
        let local = cell &- (block &<< 3)
        let index = blockIndex(block)
        guard index >= 0 else { return nil }

        var corners = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0))
        let isInside = local.x < 7 && local.y < 7 && local.z < 7
        let found: Bool = withUnsafeMutableBytes(of: &corners) { bytes in
            let corners = bytes.bindMemory(to: Float.self)
            let here = voxels(index)
            for corner in 0..<8 {
                let voxel: Voxel
                let (x, y, z) = (Int(local.x) + corner & 1, Int(local.y) + corner >> 1 & 1, Int(local.z) + corner >> 2)
                if isInside {
                    voxel = here[(z * 8 + y) * 8 + x]
                } else {
                    let shift = SIMD3<Int32>(Int32(x >> 3), Int32(y >> 3), Int32(z >> 3))
                    let other = shift == .zero ? index : blockIndex(block &+ shift)
                    guard other >= 0 else { return false }
                    voxel = voxels(other)[((z & 7) * 8 + y & 7) * 8 + x & 7]
                }
                // The largest distance means "far in front", which says nothing about where the surface is.
                guard voxel.weight > 0, voxel.distance < 32000 else { return false }
                corners[corner] = Float(voxel.distance)
            }
            return true
        }
        guard found else { return nil }
        let c = corners
        let (x00, x10) = (c.0 + (c.1 - c.0) * f.x, c.2 + (c.3 - c.2) * f.x)
        let (x01, x11) = (c.4 + (c.5 - c.4) * f.x, c.6 + (c.7 - c.6) * f.x)
        let (y0, y1) = (x00 + (x10 - x00) * f.y, x01 + (x11 - x01) * f.y)
        let dx = ((c.1 - c.0) * (1 - f.y) + (c.3 - c.2) * f.y) * (1 - f.z)
            + ((c.5 - c.4) * (1 - f.y) + (c.7 - c.6) * f.y) * f.z
        let dy = (x10 - x00) * (1 - f.z) + (x11 - x01) * f.z
        let scale = truncation / Voxel.one
        return ((y0 + (y1 - y0) * f.z) * scale, SIMD3(dx, dy, y1 - y0) * (scale / voxelSize))
    }
}
