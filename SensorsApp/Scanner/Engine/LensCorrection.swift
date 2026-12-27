import Foundation

/// Straightens a depth image that a camera lens has bent.
///
/// For each pixel of an ideal camera it knows the place in the real image that shows the same thing.
struct LensCorrection: Sendable {
    let width: Int
    let height: Int
    private let places: [SIMD2<Float>]

    /// `table` gives the outward shift, as a share of the radius, at equal steps from the center of the lens to
    /// the farthest corner. It is the camera's `lensDistortionLookupTable`.
    init(table: [Float], width: Int, height: Int, centerX: Float, centerY: Float) {
        self.width = width
        self.height = height
        let farX = max(centerX, Float(width - 1) - centerX)
        let farY = max(centerY, Float(height - 1) - centerY)
        let farthest = (farX * farX + farY * farY).squareRoot()
        var places: [SIMD2<Float>] = []
        places.reserveCapacity(width * height)
        for v in 0..<height {
            for u in 0..<width {
                let (dx, dy) = (Float(u) - centerX, Float(v) - centerY)
                var shift: Float = 0
                if table.count > 1 {
                    let place = min((dx * dx + dy * dy).squareRoot() / farthest, 1) * Float(table.count - 1)
                    let index = min(Int(place), table.count - 2)
                    let share = place - Float(index)
                    shift = table[index] * (1 - share) + table[index + 1] * share
                }
                places.append(SIMD2(centerX + dx * (1 + shift), centerY + dy * (1 + shift)))
            }
        }
        self.places = places
    }

    /// The nearest real pixel for each corrected pixel, or nil outside the image.
    func nearest(_ i: Int) -> (x: Int, y: Int)? {
        let (x, y) = (Int(places[i].x.rounded()), Int(places[i].y.rounded()))
        return x >= 0 && y >= 0 && x < width && y < height ? (x, y) : nil
    }

    /// Reads corrected depth from the real image.
    func straighten(_ depth: (_ x: Int, _ y: Int) -> Float) -> [Float] {
        places.indices.map { i in
            guard let (nearestX, nearestY) = nearest(i) else { return 0 }
            let closest = depth(nearestX, nearestY)
            let (x, y) = (Int(places[i].x.rounded(.down)), Int(places[i].y.rounded(.down)))
            guard closest > 0, x >= 0, y >= 0, x + 1 < width, y + 1 < height else { return closest }
            let (a, b, c, d) = (depth(x, y), depth(x + 1, y), depth(x, y + 1), depth(x + 1, y + 1))
            // Across an edge, blending would invent points between the near and the far side.
            let step = closest * 0.02
            guard abs(a - closest) < step, abs(b - closest) < step, abs(c - closest) < step, abs(d - closest) < step else {
                return closest
            }
            let (fx, fy) = (places[i].x - Float(x), places[i].y - Float(y))
            // One over depth changes evenly across a flat surface, depth itself doesn't.
            let top = (1 - fx) / a + fx / b
            let bottom = (1 - fx) / c + fx / d
            return 1 / (top * (1 - fy) + bottom * fy)
        }
    }
}
