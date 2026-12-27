import Foundation

/// A piece of a camera picture, brightness only.
struct GrayImage: Sendable {
    var width: Int
    var height: Int
    var pixels: [Float]

    @inline(__always) subscript(x: Int, y: Int) -> Float { pixels[y * width + x] }

    /// Averages blocks of pixels.
    func reduced(by factor: Int) -> GrayImage {
        guard factor > 1 else { return self }
        let (newWidth, newHeight) = (width / factor, height / factor)
        var result = GrayImage(width: newWidth, height: newHeight, pixels: [])
        result.pixels.reserveCapacity(newWidth * newHeight)
        for y in 0..<newHeight {
            for x in 0..<newWidth {
                var sum: Float = 0
                for v in 0..<factor {
                    for u in 0..<factor { sum += self[x * factor + u, y * factor + v] }
                }
                result.pixels.append(sum / Float(factor * factor))
            }
        }
        return result
    }

    /// Catmull-Rom. Straight-line interpolation would pull matches toward whole pixels.
    @inline(__always) fileprivate static func weights(_ t: Float) -> SIMD4<Float> {
        SIMD4(
            t * (-0.5 + t * (1 - 0.5 * t)),
            1 + t * t * (-2.5 + 1.5 * t),
            t * (0.5 + t * (2 - 1.5 * t)),
            t * t * (-0.5 + 0.5 * t))
    }
}

/// The same moment from two lenses.
struct StereoPair: Sendable {
    /// Around the aim point, which is its center. This is the camera distances are measured from.
    var main: GrayImage
    var mainIntrinsics: Intrinsics
    var second: GrayImage
    var secondIntrinsics: Intrinsics
    /// Turns a point seen by the main camera into the second camera's coordinates, in meters.
    var mainToSecond: Pose
}

struct StereoMatch: Sendable, Equatable {
    /// One over the distance in meters. This is what a lens pair really measures, so averages are taken of it.
    var inverseDistance: Float
    /// The likely error of `inverseDistance` from matching alone.
    var matchingError: Float
    /// How much the second lens points away from where the calibration says, in radians, as if the target were
    /// `inverseDistance` away.
    var misalignment: SIMD2<Float>
}

enum StereoProblem: Error, Equatable {
    /// Too little detail at the aim point.
    case plain
    /// The detail could not be found in the second picture.
    case noMatch
    /// Several places look the same, such as a fence.
    case repetitive

    var message: String {
        switch self {
        case .plain: "Too plain to compare. Aim at an edge or a pattern."
        case .noMatch: "The two pictures don't match here. Hold still, and don't cover a lens."
        case .repetitive: "This looks the same in several places. Aim at something that stands out."
        }
    }
}

/// Finds how far away the aim point is by looking for it in a second lens's picture.
///
/// For each possible distance it predicts where the patch would appear, and keeps the distance where the pictures agree
/// best. The lenses are only centimeters apart, so far away a tiny error in the angle becomes a large one in distance.
struct StereoMatcher {
    /// Half the size of the compared patch, in main camera pixels.
    var radius = 28
    var nearest: Float = 0.4
    /// How far the second lens may point away from its calibration, in radians.
    var maxMisalignment: Float = 0.003

    /// With a recent match of the same target as `previous`, only distances around it are tried first, which takes a
    /// fraction of the work.
    func match(
        _ pair: StereoPair, correction: SIMD2<Float> = .zero, previous: StereoMatch? = nil
    ) -> Result<StereoMatch, StereoProblem> {
        let factor = max(1, Int((pair.secondIntrinsics.fx / pair.mainIntrinsics.fx).rounded()))
        let second = pair.second.reduced(by: factor)
        let lens = pair.secondIntrinsics.scaled(
            fromWidth: Float(second.width * factor), height: Float(second.height * factor),
            toWidth: second.width, height: second.height)
        guard let patch = Patch(pair, radius: radius, lens: lens, correction: correction) else {
            return .failure(.plain)
        }

        // One pixel along the search line is this much inverse distance.
        let (direction, pixels) = patch.searchLine
        guard pixels > 0 else { return .failure(.noMatch) }
        let step = 1 / pixels
        let slack = Int((maxMisalignment * lens.fx).rounded(.up))
        let last = Int((pixels / nearest).rounded(.up))
        if let previous {
            let shift = (previous.misalignment - correction) * SIMD2(lens.fx, lens.fy)
            let across = shift.y * direction.x - shift.x * direction.y
            let start = (along: previous.inverseDistance * pixels, across: across)
            // Must stay near the start, or it has slid off to something else.
            if case .success(let match) = refine(patch, second, from: start, step: step, lens: lens, correction: correction, reach: 4) {
                return .success(match)
            }
        }
        var rows: [[Float]] = []
        for across in -slack...slack {
            // Slightly past infinity, because a misaligned lens can see a far target there.
            rows.append((-slack...last).map { along in
                patch.score(second, inverse: Float(along) * step, across: Float(across), stride: 2) ?? -1
            })
        }
        var best = (score: Float(-1), row: 0, column: 0)
        for (row, scores) in rows.enumerated() {
            for (column, score) in scores.enumerated() where score > best.score { best = (score, row, column) }
        }
        guard best.score > 0.6 else { return .failure(.noMatch) }
        for (column, score) in rows[best.row].enumerated()
        where abs(column - best.column) > 6 && score > best.score - 0.06 {
            // Only a separate peak counts, not the slope of the best one.
            let between = rows[best.row][min(column, best.column)...max(column, best.column)].min() ?? 0
            if between < best.score - 0.15 { return .failure(.repetitive) }
        }

        return refine(
            patch, second, from: (Float(best.column - slack), Float(best.row - slack)), step: step, lens: lens,
            correction: correction, reach: 3)
    }

    /// Improves a match to a small part of a pixel by fitting a curve through nearby scores.
    /// Fails if that leads further than `reach` pixels away.
    private func refine(
        _ patch: Patch, _ second: GrayImage, from start: (along: Float, across: Float), step: Float, lens: Intrinsics,
        correction: SIMD2<Float>, reach limit: Float
    ) -> Result<StereoMatch, StereoProblem> {
        var (along, across) = start
        var score: Float = 0
        var curvature: Float = 0
        for reach in [Float(1), 0.5, 0.5] {
            func at(_ a: Float, _ b: Float) -> Float? {
                patch.score(second, inverse: (along + a) * step, across: across + b, stride: 1)
            }
            guard let middle = at(0, 0), let left = at(-reach, 0), let right = at(reach, 0),
                  let up = at(0, -reach), let down = at(0, reach) else { return .failure(.noMatch) }
            func peak(_ a: Float, _ b: Float) -> Float {
                let bend = a - 2 * middle + b
                return bend < -1e-6 ? max(-1, min(1, (a - b) / (2 * bend))) * reach : 0
            }
            curvature = max(0, 2 * middle - left - right) / (reach * reach)
            score = middle
            along += peak(left, right)
            across += peak(up, down)
        }
        guard abs(along - start.along) < limit, abs(across - start.across) < limit else { return .failure(.noMatch) }
        guard score > 0.75 else { return .failure(.noMatch) }
        // An edge that runs along the search line looks the same everywhere on it.
        guard curvature > 0.002 else { return .failure(.plain) }

        // Neighboring pixels are not independent, so count about a quarter of them.
        let samples = Float((2 * radius + 1) * (2 * radius + 1)) / 4
        let error = (2 * max(0.0005, 1 - score) / (curvature * samples)).squareRoot()
        let inverse = along * step
        let direction = patch.searchLine.direction
        let shift = SIMD2(-direction.y, direction.x) * across
        return .success(StereoMatch(
            inverseDistance: inverse, matchingError: error * step,
            misalignment: correction + SIMD2(shift.x / lens.fx, shift.y / lens.fy)))
    }
}

/// How two lenses sit relative to each other, for the aim point.
struct StereoGeometry: Sendable {
    /// The aim point's direction from the main camera, scaled so that its depth is 1.
    var ray: SIMD3<Float>
    var mainToSecond: Pose

    /// Meters between the lenses.
    var baseline: Float { mainToSecond.t.length }

    /// Where the second camera sees the aim point, as sideways and downward distance at depth 1.
    func seen(atInverse inverse: Float) -> SIMD2<Float> {
        let point = mainToSecond.rotate(ray) + mainToSecond.t * inverse
        return SIMD2(point.x / point.z, point.y / point.z)
    }

    /// The misalignment of the second lens, found by aiming at something whose distance is known.
    /// Pass 0 as `inverse` for something very far away.
    func misalignment(_ match: StereoMatch, knownInverse inverse: Float) -> SIMD2<Float> {
        match.misalignment + seen(atInverse: match.inverseDistance) - seen(atInverse: inverse)
    }
}

extension StereoMatcher {
    /// The part of the second picture the target can be in, in pixels. The rest never has to be copied.
    func searchArea(_ geometry: StereoGeometry, main: Intrinsics, second: Intrinsics) -> (x: ClosedRange<Int>, y: ClosedRange<Int>) {
        let (far, near) = (geometry.seen(atInverse: 0), geometry.seen(atInverse: 1 / nearest))
        // The patch itself, turned a little, and room for a misaligned lens.
        let margin = Float(radius + 6) / main.fx * 1.3 + 3 * maxMisalignment
        func range(_ a: Float, _ b: Float, _ focal: Float, _ center: Float) -> ClosedRange<Int> {
            let (low, high) = (min(a, b) - margin, max(a, b) + margin)
            return Int((low * focal + center).rounded(.down))...Int((high * focal + center).rounded(.up))
        }
        return (range(far.x, near.x, second.fx, second.cx), range(far.y, near.y, second.fy, second.cy))
    }
}

extension StereoPair {
    var geometry: StereoGeometry { StereoGeometry(ray: mainRay(0, 0), mainToSecond: mainToSecond) }

    /// The direction of a pixel given from the aim point, scaled so that its depth is 1.
    @inline(__always) func mainRay(_ x: Float, _ y: Float) -> SIMD3<Float> {
        SIMD3((Float(main.width - 1) / 2 + x - mainIntrinsics.cx) / mainIntrinsics.fx,
              (Float(main.height - 1) / 2 + y - mainIntrinsics.cy) / mainIntrinsics.fy, 1)
    }
}

/// The pixels around the aim point, prepared for comparing.
private struct Patch {
    /// The rays already turned to the second camera.
    private var rays: [SIMD3<Float>] = []
    private var values: [Float] = []
    private let side: Int
    private let offset: SIMD3<Float>
    private let lens: Intrinsics
    private let correction: SIMD2<Float>
    let searchLine: (direction: SIMD2<Float>, pixels: Float)

    init?(_ pair: StereoPair, radius: Int, lens: Intrinsics, correction: SIMD2<Float>) {
        side = 2 * radius + 1
        let (left, top) = ((pair.main.width - side) / 2, (pair.main.height - side) / 2)
        guard left >= 0, top >= 0 else { return nil }
        for y in 0..<side {
            for x in 0..<side {
                values.append(pair.main[left + x, top + y])
                let ray = pair.mainRay(Float(left + x) - Float(pair.main.width - 1) / 2,
                                       Float(top + y) - Float(pair.main.height - 1) / 2)
                rays.append(pair.mainToSecond.rotate(ray))
            }
        }
        let mean = values.reduce(0, +) / Float(values.count)
        let spread = (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(values.count)).squareRoot()
        // Of 255. Camera noise alone is around 1 to 2.
        guard spread > 3 else { return nil }
        offset = pair.mainToSecond.t
        self.lens = lens
        self.correction = correction

        let center = rays[rays.count / 2]
        let (t, z) = (pair.mainToSecond.t, center.z)
        let line = SIMD2(lens.fx * (t.x - center.x / z * t.z) / z, lens.fy * (t.y - center.y / z * t.z) / z)
        let length = (line * line).sum().squareRoot()
        searchLine = (length > 0 ? line / length : line, length)
    }

    /// How well the pictures agree if the patch is this far away, from -1 to 1. Ignores brightness and contrast.
    func score(_ image: GrayImage, inverse: Float, across: Float, stride step: Int) -> Float? {
        let shift = SIMD2(-searchLine.direction.y, searchLine.direction.x) * across
        // The patch stays a four-sided shape, so its corners tell whether all of it is in the picture.
        func place(_ index: Int) -> SIMD2<Float> {
            let point = rays[index] + offset * inverse
            return SIMD2(
                lens.fx * (point.x / point.z + correction.x) + lens.cx, lens.fy * (point.y / point.z + correction.y) + lens.cy) + shift
        }
        for corner in [0, side - 1, side * (side - 1), side * side - 1] {
            let place = place(corner)
            guard place.x >= 1, place.y >= 1, place.x < Float(image.width - 2), place.y < Float(image.height - 2) else { return nil }
        }
        var (n, a, b, aa, bb, ab): (Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0)
        image.pixels.withUnsafeBufferPointer { pixels in
            for row in stride(from: 0, to: side, by: step) {
                for column in stride(from: 0, to: side, by: step) {
                    let index = row * side + column
                    let place = place(index)
                    let (x, y) = (Int(place.x), Int(place.y))
                    let across = GrayImage.weights(place.x - Float(x))
                    let down = GrayImage.weights(place.y - Float(y))
                    var other: Float = 0
                    for line in 0..<4 {
                        let start = (y + line - 1) * image.width + x - 1
                        let values = SIMD4(pixels[start], pixels[start + 1], pixels[start + 2], pixels[start + 3])
                        other += (values * across).sum() * down[line]
                    }
                    let value = values[index]
                    n += 1; a += value; b += other
                    aa += value * value; bb += other * other; ab += value * other
                }
            }
        }
        let product = (aa - a * a / n) * (bb - b * b / n)
        return product > 1 ? (ab - a * b / n) / product.squareRoot() : nil
    }
}
