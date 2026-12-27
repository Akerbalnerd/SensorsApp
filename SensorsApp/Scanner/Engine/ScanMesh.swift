import Foundation

/// A triangle mesh in meters.
struct ScanMesh: Sendable {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    /// Red, green, blue, 255.
    var colors: [SIMD4<UInt8>] = []
    var indices: [UInt32] = []

    var triangleCount: Int { indices.count / 3 }
    var isEmpty: Bool { indices.isEmpty }

    /// Width, height and depth of the box around the mesh.
    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        guard var low = positions.first else { return nil }
        var high = low
        for p in positions {
            low = pointwiseMin(low, p)
            high = pointwiseMax(high, p)
        }
        return (low, high)
    }

    mutating func computeNormals() {
        normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for i in stride(from: 0, to: indices.count, by: 3) {
            let (a, b, c) = (Int(indices[i]), Int(indices[i + 1]), Int(indices[i + 2]))
            let normal = (positions[b] - positions[a]).cross(positions[c] - positions[a])
            normals[a] += normal
            normals[b] += normal
            normals[c] += normal
        }
        for i in normals.indices { normals[i] = normals[i].normalized }
    }

    mutating func removeUnusedVertices() {
        var newIndex = [UInt32](repeating: .max, count: positions.count)
        var count = 0
        for index in indices where newIndex[Int(index)] == .max { newIndex[Int(index)] = 0 }
        for i in positions.indices where newIndex[i] == 0 {
            newIndex[i] = UInt32(count)
            positions[count] = positions[i]
            colors[count] = colors[i]
            if !normals.isEmpty { normals[count] = normals[i] }
            count += 1
        }
        positions.removeLast(positions.count - count)
        colors.removeLast(colors.count - count)
        if !normals.isEmpty { normals.removeLast(normals.count - count) }
        for i in indices.indices { indices[i] = newIndex[Int(indices[i])] }
    }

    /// Removes loose pieces with fewer triangles than `share` of the largest piece.
    mutating func removeSmallPieces(below share: Double) {
        var parent = Array(0..<UInt32(positions.count))
        func root(_ i: UInt32) -> UInt32 {
            var i = i
            while parent[Int(i)] != i {
                parent[Int(i)] = parent[Int(parent[Int(i)])]
                i = parent[Int(i)]
            }
            return i
        }
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = root(indices[i])
            parent[Int(root(indices[i + 1]))] = a
            parent[Int(root(indices[i + 2]))] = a
        }
        var sizes = [Int](repeating: 0, count: positions.count)
        for i in stride(from: 0, to: indices.count, by: 3) { sizes[Int(root(indices[i]))] += 1 }
        let limit = Int(Double(sizes.max() ?? 0) * share)
        var kept: [UInt32] = []
        kept.reserveCapacity(indices.count)
        for i in stride(from: 0, to: indices.count, by: 3) where sizes[Int(root(indices[i]))] >= limit {
            kept += indices[i..<(i + 3)]
        }
        indices = kept
        removeUnusedVertices()
    }

    mutating func scale(by factor: Float) {
        for i in positions.indices { positions[i] *= factor }
    }
}
