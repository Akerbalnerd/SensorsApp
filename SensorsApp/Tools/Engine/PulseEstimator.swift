import Foundation

/// Finds a heart rate in the brightness of a fingertip held over the camera and flash.
/// Each beat pushes blood into the finger, which lets a little less light through.
struct PulseEstimator: Sendable {
    struct Result: Equatable, Sendable {
        var beatsPerMinute: Double
        /// How regular the signal is, from 0 to 1.
        var quality: Double
    }

    static let window = 10.0
    private static let rate = 30.0
    private static let rates = 40.0...200.0

    private var samples: [(time: Double, value: Double)] = []

    var duration: Double { (samples.last?.time ?? 0) - (samples.first?.time ?? 0) }

    mutating func add(_ value: Double, at time: Double) {
        if let last = samples.last, time <= last.time { return }
        samples.append((time, value))
        samples.removeAll { time - $0.time > Self.window }
    }

    mutating func reset() { samples = [] }

    /// The pulse wave with slow changes removed, upright, scaled to about -1 to 1.
    var wave: [Double] {
        let values = filtered()
        let peak = values.map(abs).max() ?? 0
        return peak > 0 ? values.map { -$0 / peak } : values
    }

    /// Nil until there is enough of a regular signal.
    func estimate() -> Result? {
        guard duration >= 5 else { return nil }
        let values = filtered()
        let energy = values.reduce(0) { $0 + $1 * $1 } / Double(values.count)
        guard energy > 0 else { return nil }

        // A pulse looks like itself one beat later.
        let shortest = Int(Self.rate * 60 / Self.rates.upperBound)
        let longest = min(Int(Self.rate * 60 / Self.rates.lowerBound), values.count / 2)
        guard shortest > 1, longest > shortest + 2 else { return nil }
        let match = (0...longest + 1).map { lag -> Double in
            var sum = 0.0
            for index in 0..<(values.count - lag) { sum += values[index] * values[index + lag] }
            return sum / Double(values.count - lag) / energy
        }
        let peaks = (shortest...longest).filter { match[$0] > match[$0 - 1] && match[$0] >= match[$0 + 1] }
        guard let highest = peaks.map({ match[$0] }).max(), highest > 0.4,
              // Two beats later matches just as well, so take the first good one.
              let lag = peaks.first(where: { match[$0] > highest * 0.85 }) else { return nil }
        let bend = match[lag - 1] - 2 * match[lag] + match[lag + 1]
        let exact = Double(lag) + (bend < 0 ? (match[lag - 1] - match[lag + 1]) / (2 * bend) : 0)
        return Result(beatsPerMinute: 60 * Self.rate / exact, quality: min(1, match[lag]))
    }

    /// Evenly spaced samples with everything slower or faster than a pulse smoothed away.
    private func filtered() -> [Double] {
        guard let start = samples.first?.time, samples.count > 10, duration > 1 else { return [] }
        var even: [Double] = []
        var index = 0
        for step in 0...Int(duration * Self.rate) {
            let time = start + Double(step) / Self.rate
            while index + 2 < samples.count, samples[index + 1].time < time { index += 1 }
            let (a, b) = (samples[index], samples[index + 1])
            even.append(a.value + (b.value - a.value) * min(1, max(0, (time - a.time) / (b.time - a.time))))
        }
        // Twice, because breathing and finger pressure change the light far more than a pulse does.
        return Self.smoothed(Self.leveled(Self.leveled(even)), radius: 2)
    }

    private static func leveled(_ values: [Double]) -> [Double] {
        zip(values, smoothed(smoothed(values, radius: 12), radius: 12)).map { $0 - $1 }
    }

    private static func smoothed(_ values: [Double], radius: Int) -> [Double] {
        var sums = [0.0]
        for value in values { sums.append(sums.last! + value) }
        return values.indices.map { index in
            let (low, high) = (max(0, index - radius), min(values.count, index + radius + 1))
            return (sums[high] - sums[low]) / Double(high - low)
        }
    }
}
