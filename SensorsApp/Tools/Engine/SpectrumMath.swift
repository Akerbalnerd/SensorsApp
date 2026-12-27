import Foundation

/// Turns the strength of each frequency into bars that match how we hear.
enum SpectrumMath {
    static let lowest = 40.0
    static let highest = 18_000.0
    /// The quietest and loudest level shown, in decibels below the loudest possible sound.
    static let levels = -100.0 ... -10.0

    /// The loudest level in each bar. The bars are equally wide in octaves.
    static func bars(_ decibels: [Float], binWidth: Double, count: Int) -> [Double] {
        (0..<count).map { bar in
            let low = frequency(at: Double(bar) / Double(count))
            let high = frequency(at: Double(bar + 1) / Double(count))
            let first = min(decibels.count - 1, max(1, Int((low / binWidth).rounded())))
            let last = min(decibels.count - 1, max(first, Int((high / binWidth).rounded()) - 1))
            return Double(decibels[first...last].max() ?? -200)
        }
    }

    /// The frequency at a place from 0 to 1 along the axis.
    static func frequency(at position: Double) -> Double { lowest * pow(highest / lowest, position) }
    static func position(of frequency: Double) -> Double { log(frequency / lowest) / log(highest / lowest) }

    /// The strongest frequency, or nil when nothing stands out from the background.
    static func peak(_ decibels: [Float], binWidth: Double) -> Double? {
        let first = max(1, Int(lowest / binWidth))
        let last = min(decibels.count - 2, Int(highest / binWidth))
        guard first < last, let index = (first...last).max(by: { decibels[$0] < decibels[$1] }) else { return nil }
        let average = decibels[first...last].reduce(0, +) / Float(last - first + 1)
        guard decibels[index] > average + 20, decibels[index] > -90 else { return nil }
        let (a, b, c) = (Double(decibels[index - 1]), Double(decibels[index]), Double(decibels[index + 1]))
        let bend = a - 2 * b + c
        return (Double(index) + (bend < 0 ? (a - c) / (2 * bend) : 0)) * binWidth
    }

    /// The nearest musical note, such as "A4" for 440 Hz.
    static func note(_ frequency: Double) -> String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        let number = Int((69 + 12 * log2(frequency / 440)).rounded())
        guard number >= 0 else { return "" }
        return names[number % 12] + "\(number / 12 - 1)"
    }
}
