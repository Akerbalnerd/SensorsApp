import Foundation

/// The triangles for each of the 256 ways a surface can pass between the corners of a cell.
///
/// Corner `c` sits at (c & 1, c >> 1 & 1, c >> 2). The table is worked out rather than typed in: on each face
/// the surface always separates the inside corners, so neighboring cells agree and the mesh has no cracks.
enum MarchingCubes {
    /// The lower corner and direction (0 = x, 1 = y, 2 = z) of each cell edge.
    static let edges: [(corner: Int, axis: Int)] = (0..<3).flatMap { axis in
        (0..<8).filter { $0 >> axis & 1 == 0 }.map { (corner: $0, axis: axis) }
    }

    /// For each case, the edges crossed by each triangle, three at a time.
    static let triangles: [[Int]] = (0..<256).map { inside in
        func isInside(_ corner: Int) -> Bool { inside >> corner & 1 == 1 }
        // The surface crosses each face in directed segments. Following them around the cell gives closed loops.
        var next = [Int: Int]()
        for face in faces {
            for i in 0..<4 where isInside(face[i]) && !isInside(face[(i + 1) % 4]) {
                var start = i
                while isInside(face[(start + 3) % 4]) { start -= 1; if start < 0 { start += 4 } }
                next[edge(face[i], face[(i + 1) % 4])] = edge(face[(start + 3) % 4], face[start])
            }
        }
        var result: [Int] = []
        while let first = next.keys.min() {
            var loop = [first]
            while let following = next.removeValue(forKey: loop.last!), following != first { loop.append(following) }
            for i in 1..<(loop.count - 1) { result += [loop[0], loop[i + 1], loop[i]] }
        }
        return result
    }

    /// The corners of each face, counterclockwise when seen from outside the cell.
    private static let faces = [
        [0, 4, 6, 2], [1, 3, 7, 5],
        [0, 1, 5, 4], [2, 6, 7, 3],
        [0, 2, 3, 1], [4, 5, 7, 6],
    ]

    private static func edge(_ a: Int, _ b: Int) -> Int {
        edges.firstIndex { $0.corner == min(a, b) && 1 << $0.axis == a ^ b }!
    }
}

extension VoxelVolume {
    /// Extracts the surface. Give `blocks` to extract only part of it.
    ///
    /// Voxels with less than `minWeight` count as unseen, which leaves out surfaces that only a few frames saw.
    func mesh(blocks: [Int32]? = nil, minWeight: Int = 1) -> ScanMesh {
        let wanted = blocks ?? Array(0..<Int32(blockCount))
        guard !wanted.isEmpty else { return ScanMesh() }

        // The cells of a block also use voxels and vertices of the seven blocks after it.
        var place = [Int32](repeating: -1, count: blockCount)
        var needed = wanted
        for (i, block) in wanted.enumerated() { place[Int(block)] = Int32(i) }
        let shifts: [SIMD3<Int32>] = (0..<8).map { SIMD3(Int32($0 & 1), Int32($0 >> 1 & 1), Int32($0 >> 2)) }
        let neighbors: [Int32] = wanted.flatMap { block in
            shifts.map { blockIndex(blockCoordinates[Int(block)] &+ $0) }
        }
        for neighbor in neighbors where neighbor >= 0 && place[Int(neighbor)] < 0 {
            place[Int(neighbor)] = Int32(needed.count)
            needed.append(neighbor)
        }

        // First find where the surface crosses the three edges that start at each voxel. For each voxel keep
        // which edges are crossed (low three bits) and how many vertices of its block come before it.
        let cells = Self.voxelsPerBlock
        let crossings = UnsafeMutablePointer<UInt16>.allocate(capacity: needed.count * cells)
        defer { crossings.deallocate() }
        let tasks = 64
        var parts = [ScanMesh](repeating: ScanMesh(), count: tasks)
        var blockStart = [Int](repeating: 0, count: needed.count)
        parts.withUnsafeMutableBufferPointer { parts in
            blockStart.withUnsafeMutableBufferPointer { blockStart in
                inParallel(needed.count, tasks: tasks) { task, range in
                    var part = ScanMesh()
                    for n in range {
                        blockStart[n] = part.positions.count
                        findVertices(of: needed[n], minWeight: minWeight, into: &part, crossings + n * cells)
                    }
                    parts[task] = part
                }
            }
        }
        var mesh = ScanMesh()
        let usedTasks = min(tasks, needed.count)
        for task in 0..<usedTasks {
            let range = (needed.count * task / usedTasks)..<(needed.count * (task + 1) / usedTasks)
            for n in range { blockStart[n] += mesh.positions.count }
            mesh.positions += parts[task].positions
            mesh.colors += parts[task].colors
        }

        // Then connect them.
        var indexParts = [[UInt32]](repeating: [], count: tasks)
        indexParts.withUnsafeMutableBufferPointer { indexParts in
            inParallel(wanted.count, tasks: tasks) { task, range in
                var indices: [UInt32] = []
                for n in range {
                    let around = Array(neighbors[(n * 8)..<(n * 8 + 8)])
                    connect(around, minWeight: minWeight, into: &indices) { block, voxel, axis in
                        let position = Int(place[Int(block)])
                        let crossing = Int(crossings[position * cells + voxel])
                        let before = (crossing & ((1 << axis) - 1)).nonzeroBitCount
                        return UInt32(blockStart[position] + crossing >> 3 + before)
                    }
                }
                indexParts[task] = indices
            }
        }
        mesh.indices = Array(indexParts.joined())
        mesh.removeUnusedVertices()
        mesh.computeNormals()
        return mesh
    }

    private func findVertices(of block: Int32, minWeight: Int, into mesh: inout ScanMesh, _ crossings: UnsafeMutablePointer<UInt16>) {
        let coordinate = blockCoordinates[Int(block)]
        let origin = SIMD3<Float>(coordinate &* 8)
        let here = voxels(block)
        let next = (0..<3).map { axis -> UnsafeMutablePointer<Voxel>? in
            var other = coordinate
            other[axis] += 1
            let index = blockIndex(other)
            return index >= 0 ? voxels(index) : nil
        }
        var count: UInt16 = 0
        for i in 0..<Self.voxelsPerBlock {
            var mask: UInt16 = 0
            defer { crossings[i] = mask }
            mask = count << 3
            let a = here[i]
            guard Int(a.weight) >= minWeight else { continue }
            let local = SIMD3<Int>(i & 7, i >> 3 & 7, i >> 6)
            for axis in 0..<3 {
                let stride = 1 << (3 * axis)
                let b: Voxel
                if local[axis] < 7 {
                    b = here[i + stride]
                } else if let other = next[axis] {
                    b = other[i - 7 * stride]
                } else {
                    continue
                }
                guard Int(b.weight) >= minWeight, (a.distance < 0) != (b.distance < 0) else { continue }
                let share = Float(a.distance) / (Float(a.distance) - Float(b.distance))
                var position = origin + SIMD3<Float>(SIMD3<Int32>(truncatingIfNeeded: local))
                position[axis] += share
                mesh.positions.append(position * voxelSize)
                func blend(_ x: UInt8, _ y: UInt8) -> UInt8 {
                    if a.colorWeight == 0 { return y }
                    if b.colorWeight == 0 { return x }
                    return UInt8(Float(x) * (1 - share) + Float(y) * share + 0.5)
                }
                let hasColor = a.colorWeight > 0 || b.colorWeight > 0
                mesh.colors.append(hasColor
                    ? SIMD4(blend(a.red, b.red), blend(a.green, b.green), blend(a.blue, b.blue), 255)
                    : SIMD4(190, 190, 190, 255))
                mask |= 1 << UInt16(axis)
                count += 1
            }
        }
    }

    private func connect(
        _ around: [Int32], minWeight: Int, into indices: inout [UInt32],
        vertex: (_ block: Int32, _ voxel: Int, _ axis: Int) -> UInt32
    ) {
        let edges = MarchingCubes.edges
        var distances = [Int](repeating: 0, count: 8)
        for i in 0..<Self.voxelsPerBlock {
            let (x, y, z) = (i & 7, i >> 3 & 7, i >> 6)
            var inside = 0
            var isSeen = true
            for corner in 0..<8 {
                let place = cornerPlace(x, y, z, corner)
                let block = around[place.neighbor]
                guard block >= 0 else { isSeen = false; break }
                let voxel = voxels(block)[place.voxel]
                guard Int(voxel.weight) >= minWeight else { isSeen = false; break }
                distances[corner] = Int(voxel.distance)
                if voxel.distance < 0 { inside |= 1 << corner }
            }
            guard isSeen, inside != 0, inside != 255 else { continue }
            // Next to a real surface the distance changes smoothly. A leap comes from two surfaces seen
            // from opposite sides, or from the far edge of the stored band.
            let isReal = edges.allSatisfy { edge in
                let (a, b) = (distances[edge.corner], distances[edge.corner | 1 << edge.axis])
                return (a < 0) == (b < 0) || abs(a - b) < 29000
            }
            guard isReal else { continue }
            for edge in MarchingCubes.triangles[inside] {
                let (corner, axis) = edges[edge]
                let place = cornerPlace(x, y, z, corner)
                indices.append(vertex(around[place.neighbor], place.voxel, axis))
            }
        }
    }

    /// Which of the eight blocks around a cell holds one of its corners, and which voxel in that block it is.
    @inline(__always)
    private func cornerPlace(_ x: Int, _ y: Int, _ z: Int, _ corner: Int) -> (neighbor: Int, voxel: Int) {
        let cx = x + (corner & 1)
        let cy = y + (corner >> 1 & 1)
        let cz = z + (corner >> 2)
        let neighbor = (cx >> 3) | (cy >> 3) << 1 | (cz >> 3) << 2
        let voxel = (cx & 7) | (cy & 7) << 3 | (cz & 7) << 6
        return (neighbor, voxel)
    }
}
