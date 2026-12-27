import Foundation

/// Counts bright specks in the pictures of a covered camera. Strong radiation makes them, but so does the camera itself.
///
/// It first learns how bright each pixel gets on its own, and then counts places that become much brighter than that.
struct SpeckCounter: Sendable {
    enum Phase: Equatable, Sendable {
        /// Light reaches the camera.
        case uncovered
        /// From 0 to 1.
        case learning(Double)
        case counting
    }

    struct State: Equatable, Sendable {
        var phase = Phase.uncovered
        var count = 0
        /// How long it has been counting.
        var seconds = 0.0

        /// Specks a minute, and how far off chance alone could make that. Nil until there is something to go by.
        var rate: (perMinute: Double, error: Double)? {
            guard seconds >= 30 else { return nil }
            return (Double(count) / seconds * 60, Double(max(1, count)).squareRoot() / seconds * 60)
        }
    }

    static let learningFrames = 120
    /// Pictures whose noise decides how much brighter a speck must be.
    private static let noiseFrames = 60
    /// Radiation makes single specks. This many at once is light getting in.
    private static let mostSpecksAtOnce = 10
    /// Brightness from 0 to 255 up to which the camera counts as covered.
    private static let darkMean = 24

    let width: Int
    let height: Int
    private(set) var state = State()
    /// The brightest each pixel has been without counting as a speck.
    private var usual: [UInt8]
    private var learned = 0
    /// How far the most unusual pixel of each recent picture was above its usual brightness.
    private var peaks: [Int] = []
    private var lastTime: Double?

    init(width: Int, height: Int) {
        (self.width, self.height) = (width, height)
        usual = Array(repeating: 0, count: width * height)
    }

    /// Adds one picture of brightness values.
    mutating func add(_ pixels: UnsafePointer<UInt8>, rowBytes: Int, at time: Double) {
        // A gap means the camera was interrupted.
        let elapsed = min(0.5, max(0, time - (lastTime ?? time)))
        lastTime = time

        guard isDark(pixels, rowBytes: rowBytes) else {
            if learned < Self.learningFrames { forget() }
            state.phase = .uncovered
            return
        }
        guard learned >= Self.learningFrames else {
            learn(pixels, rowBytes: rowBytes)
            return
        }
        state.phase = .counting
        let peak = highestAboveUsual(pixels, rowBytes: rowBytes)
        let needed = threshold
        remember(peak)
        if peak > needed {
            guard let found = specks(in: pixels, rowBytes: rowBytes, above: needed) else { return }
            state.count += found
        }
        state.seconds += elapsed
    }

    /// Twice the usual peak would do for even noise, but some pixels are jumpy.
    private var threshold: Int { max(16, peaks.sorted()[peaks.count / 2] * 2 + 6) }

    private mutating func remember(_ peak: Int) {
        peaks.append(peak)
        peaks.removeFirst(max(0, peaks.count - Self.noiseFrames))
    }

    private mutating func forget() {
        guard learned > 0 else { return }
        learned = 0
        peaks = []
        usual = Array(repeating: 0, count: width * height)
    }

    private mutating func learn(_ pixels: UnsafePointer<UInt8>, rowBytes: Int) {
        // The first pictures are all news, so they say nothing about the noise.
        if learned >= Self.learningFrames - Self.noiseFrames { remember(highestAboveUsual(pixels, rowBytes: rowBytes)) }
        usual.withUnsafeMutableBufferPointer { usual in
            for y in 0..<height {
                let (row, known) = (pixels + y * rowBytes, usual.baseAddress! + y * width)
                for x in 0..<width { known[x] = max(known[x], row[x]) }
            }
        }
        learned += 1
        state.phase = learned < Self.learningFrames
            ? .learning(Double(learned) / Double(Self.learningFrames)) : .counting
    }

    private func isDark(_ pixels: UnsafePointer<UInt8>, rowBytes: Int) -> Bool {
        var (sum, count) = (0, 0)
        for y in stride(from: 0, to: height, by: 8) {
            for x in stride(from: 0, to: width, by: 8) {
                sum += Int(pixels[y * rowBytes + x])
                count += 1
            }
        }
        return count > 0 && sum <= Self.darkMean * count
    }

    private func highestAboveUsual(_ pixels: UnsafePointer<UInt8>, rowBytes: Int) -> Int {
        var highest: UInt8 = 0
        usual.withUnsafeBufferPointer { usual in
            for y in 0..<height {
                let (row, known) = (pixels + y * rowBytes, usual.baseAddress! + y * width)
                // Without branches, so that the processor can do many pixels at once.
                for x in 0..<width { highest = max(highest, max(row[x], known[x]) &- known[x]) }
            }
        }
        return Int(highest)
    }

    /// The number of separate bright places, or nil if there are so many that it must be light.
    private mutating func specks(in pixels: UnsafePointer<UInt8>, rowBytes: Int, above needed: Int) -> Int? {
        var places: [(x: Int, y: Int)] = []
        var bright: [Int] = []
        for y in 0..<height {
            for x in 0..<width where Int(pixels[y * rowBytes + x]) - Int(usual[y * width + x]) > needed {
                bright.append(y * width + x)
                // One hit often lights up a few pixels next to each other.
                if !places.contains(where: { abs($0.x - x) <= 6 && abs($0.y - y) <= 6 }) { places.append((x, y)) }
                if places.count > Self.mostSpecksAtOnce { return nil }
            }
        }
        // A pixel that does this again is a bad pixel, so it only counts once.
        for index in bright { usual[index] = pixels[index / width * rowBytes + index % width] }
        return places.count
    }
}
