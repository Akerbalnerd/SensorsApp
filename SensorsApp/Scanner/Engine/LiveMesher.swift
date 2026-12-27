import Foundation

/// Rebuilds only the parts of the live mesh that changed.
final class LiveMesher: @unchecked Sendable {
    /// A cube of 4 × 4 × 4 blocks, drawn as one object.
    typealias Chunk = SIMD3<Int32>

    private var blocks: [Chunk: [Int32]] = [:]
    private var knownBlocks = 0
    /// Chunks to rebuild, oldest first.
    private var waiting: [Chunk] = []
    private var isWaiting: Set<Chunk> = []

    /// Returns new meshes for up to `limit` chunks.
    func update(from scanner: ScanReconstructor, limit: Int) -> [Chunk: ScanMesh] {
        let volume = scanner.volume
        while knownBlocks < volume.blockCount {
            blocks[volume.blockCoordinates[knownBlocks] &>> 2, default: []].append(Int32(knownBlocks))
            knownBlocks += 1
        }
        for block in scanner.takeChangedBlocks() {
            let chunk = volume.blockCoordinates[Int(block)] &>> 2
            if isWaiting.insert(chunk).inserted { waiting.append(chunk) }
        }
        let next = waiting.prefix(limit)
        waiting.removeFirst(next.count)
        isWaiting.subtract(next)
        var meshes: [Chunk: ScanMesh] = [:]
        for chunk in next {
            meshes[chunk] = volume.mesh(blocks: blocks[chunk], minWeight: Int(VoxelVolume.fullWeight * 0.35))
        }
        return meshes
    }
}
