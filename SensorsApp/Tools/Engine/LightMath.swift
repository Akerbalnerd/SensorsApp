import Foundation

/// Brightness worked out from the exposure the camera chooses.
enum LightMath {
    /// The exposure value at ISO 100. `offset` is how many stops brighter than intended the picture is.
    static func exposureValue(aperture: Double, duration: Double, iso: Double, offset: Double) -> Double? {
        guard aperture > 0, duration > 0, iso > 0 else { return nil }
        return log2(aperture * aperture / duration * 100 / iso) + offset
    }

    /// Light falling on a surface of average brightness, in lux, with the usual light meter constant of 250.
    static func lux(exposureValue: Double) -> Double { 2.5 * pow(2, exposureValue) }

    static func description(lux: Double) -> String {
        switch lux {
        case ..<1: "Moonlight or darker"
        case ..<20: "Street at night"
        case ..<100: "Dim room"
        case ..<300: "Living room"
        case ..<1000: "Office"
        case ..<10_000: "Overcast day"
        case ..<30_000: "Bright shade"
        default: "Direct sun"
        }
    }
}
