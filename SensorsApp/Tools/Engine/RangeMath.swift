import Foundation

/// A distance in meters with the range it probably lies in.
struct RangeEstimate: Sendable, Equatable {
    var distance: Double
    var low: Double
    /// Nil when it could be any distance beyond `low`.
    var high: Double?

    init(distance: Double, low: Double, high: Double?) {
        (self.distance, self.low, self.high) = (distance, max(0, low), high)
    }

    init(distance: Double, error: Double) {
        self.init(distance: distance, low: distance - error, high: distance + error)
    }

    /// From one over the distance, which is what a pair of lenses measures. Nil if it could only be negative.
    init?(inverse: Double, error: Double) {
        guard inverse + error > 0 else { return nil }
        let low = 1 / (inverse + error)
        guard inverse > 0 else { self.init(distance: .infinity, low: low, high: nil); return }
        self.init(distance: 1 / inverse, low: low, high: inverse > error ? 1 / (inverse - error) : nil)
    }

    /// The distance, or "over 20 m" when it's too far to tell.
    var text: String {
        // With no upper limit the middle value means nothing.
        high == nil ? "> " + Self.describe(low) : Self.describe(distance)
    }

    var rangeText: String {
        guard let high else { return "Too far to tell exactly" }
        return "Likely \(Self.describe(low)) to \(Self.describe(high))"
    }

    static func describe(_ meters: Double) -> String {
        if meters < 1 { return format(meters * 100, decimals: 0, unit: "cm") }
        return format(meters, decimals: meters < 10 ? 2 : meters < 100 ? 1 : 0, unit: "m")
    }
}

enum RangeMath {
    /// The likely angle error between the lenses in radians. An estimate: the lenses move a little to steady the picture,
    /// and age and warmth shift them. Matching a known distance removes the constant part.
    static func lensError(isCalibrated: Bool) -> Double { isCalibrated ? 0.00015 : 0.0005 }

    static func stereo(inverse: Double, matchingError: Double, baseline: Double, isCalibrated: Bool) -> RangeEstimate? {
        let lens = lensError(isCalibrated: isCalibrated) / baseline
        return RangeEstimate(inverse: inverse, error: (lens * lens + matchingError * matchingError).squareRoot())
    }

    /// LiDAR error in meters. An estimate from published tests, which found about 1 cm up close.
    static func lidar(distance: Double) -> RangeEstimate {
        RangeEstimate(distance: distance, error: max(0.01, distance * 0.01))
    }

    /// The distance to something of known height.
    /// `share` is how much of the picture's long side it fills, and `fieldOfView` is that side's angle in degrees
    /// before zooming in.
    static func size(height: Double, share: Double, fieldOfView: Double, zoom: Double = 1) -> RangeEstimate? {
        guard height > 0, share > 0.002, zoom > 0, fieldOfView > 0, fieldOfView < 180 else { return nil }
        let distance = height * zoom / (share * 2 * tan(fieldOfView * .pi / 360))
        // Lining up by hand is good to about 0.4 % of the picture, and few known heights are exact.
        let error = distance * hypot(0.004 / share, 0.03)
        return RangeEstimate(distance: distance, error: error)
    }

    /// The distance along the ground to the point the camera looks down at.
    /// `down` is the camera's angle below the horizon in degrees.
    static func tilt(phoneHeight: Double, down: Double) -> RangeEstimate? {
        guard phoneHeight > 0, down > 0.3, down < 89 else { return nil }
        func distance(_ angle: Double, _ height: Double) -> Double { height / tan(angle * .pi / 180) }
        // Half a degree of tilt and 5 cm of height.
        return RangeEstimate(
            distance: distance(down, phoneHeight),
            low: distance(min(89.5, down + 0.5), max(0, phoneHeight - 0.05)),
            high: down > 0.6 ? distance(down - 0.5, phoneHeight + 0.05) : nil)
    }

    /// The back camera's angle below the horizon in degrees, from gravity in the phone's axes.
    static func angleBelowHorizon(gravityX x: Double, y: Double, z: Double) -> Double {
        atan2(-z, hypot(x, y)) * 180 / .pi
    }
}
