import Foundation
import Testing
@testable import SensorsApp

struct StereoTests {
    /// Lenses like those of a Pro iPhone: a main camera and a three times longer one about 2 cm away.
    private func pair(distance: Float, tilt: SIMD3<Float> = SIMD3(0.004, -0.006, 0.01), plain: Bool = false) -> StereoPair {
        let main = Intrinsics(fx: 2800, fy: 2800, cx: 47, cy: 52)
        let second = Intrinsics(fx: 8700, fy: 8700, cx: 470, cy: 445)
        let pose = Pose(rotation: tilt, t: SIMD3(0.013, 0.015, 0.001))
        let back = pose.inverse
        var random = SystemRandomNumberGenerator()
        func brightness(_ x: Float, _ y: Float) -> Float {
            guard !plain else { return 120 }
            // Blobs a few main camera pixels wide at any distance.
            let (u, v) = (x / distance * 2800, y / distance * 2800)
            return 120 + 25 * sin(u * 0.31 + 2 * sin(v * 0.13)) + 25 * sin(v * 0.27 + 2 * sin(u * 0.09 + 1)) + 20 * sin((u + v) * 0.071)
        }
        func render(_ lens: Intrinsics, _ width: Int, _ height: Int, _ origin: SIMD3<Float>, _ turn: (SIMD3<Float>) -> SIMD3<Float>) -> GrayImage {
            var image = GrayImage(width: width, height: height, pixels: [])
            for y in 0..<height {
                for x in 0..<width {
                    let ray = turn(lens.ray(Float(x), Float(y)))
                    let hit = origin + ray * ((distance - origin.z) / ray.z)
                    image.pixels.append(brightness(hit.x, hit.y) + Float.random(in: -2...2, using: &random))
                }
            }
            return image
        }
        return StereoPair(
            main: render(main, 97, 97, .zero) { $0 }, mainIntrinsics: main,
            second: render(second, 940, 940, back.t) { back.rotate($0) }, secondIntrinsics: second, mainToSecond: pose)
    }

    @Test(arguments: [Float(0.6), 1.5, 4, 10, 20])
    func findsTheDistance(distance: Float) throws {
        let match = try StereoMatcher().match(pair(distance: distance)).get()
        // A twentieth of a pixel or better.
        #expect(abs(match.inverseDistance - 1 / distance) < 0.05 / (2800 * 0.0198), "\(match)")
        #expect(abs(match.misalignment.x) < 0.0001 && abs(match.misalignment.y) < 0.0001, "\(match)")
    }

    @Test func aKnownDistanceRemovesMisalignment() throws {
        // The lens points half a milliradian away from what the calibration says.
        func bent(_ distance: Float) -> StereoPair {
            var pair = pair(distance: distance)
            pair.mainToSecond = Pose(rotation: SIMD3(0.0035, -0.0055, 0.01), t: pair.mainToSecond.t)
            return pair
        }
        let matcher = StereoMatcher()
        let known = bent(4)
        let raw = try matcher.match(known).get()
        #expect(abs(raw.inverseDistance - 0.25) > 0.01)
        let correction = known.geometry.misalignment(raw, knownInverse: 0.25)
        let match = try matcher.match(bent(10), correction: correction).get()
        #expect(abs(match.inverseDistance - 0.1) < 0.002, "\(match)")
    }

    @Test func theSearchAreaHoldsTheTargetAtAnyDistance() throws {
        for distance in [Float(0.5), 3, 50] {
            var pair = pair(distance: distance)
            let area = StereoMatcher().searchArea(pair.geometry, main: pair.mainIntrinsics, second: pair.secondIntrinsics)
            let (x, y) = (area.x.clamped(to: 0...939), area.y.clamped(to: 0...939))
            #expect(x.count < 800 && y.count < 800)
            var crop = GrayImage(width: x.count, height: y.count, pixels: [])
            for row in y { for column in x { crop.pixels.append(pair.second[column, row]) } }
            pair.second = crop
            pair.secondIntrinsics.cx -= Float(x.lowerBound)
            pair.secondIntrinsics.cy -= Float(y.lowerBound)
            let match = try StereoMatcher().match(pair).get()
            #expect(abs(match.inverseDistance - 1 / distance) < 0.002, "\(match)")
        }
    }

    @Test func aPreviousMatchGivesTheSameAnswer() throws {
        let (near, far) = (pair(distance: 5), pair(distance: 5.3))
        let matcher = StereoMatcher()
        let first = try matcher.match(near).get()
        let tracked = try matcher.match(far, previous: first).get()
        #expect(abs(tracked.inverseDistance - 1 / 5.3) < 0.001)
        // Far from the previous target it has to search again.
        let moved = try matcher.match(pair(distance: 1.2), previous: first).get()
        #expect(abs(moved.inverseDistance - 1 / 1.2) < 0.001)
    }

    @Test func aPlainWallGivesNoDistance() {
        #expect(StereoMatcher().match(pair(distance: 3, plain: true)) == .failure(.plain))
    }

    @Test func aStripedTargetIsNotGuessed() {
        var pair = pair(distance: 3)
        let lens = pair.mainIntrinsics
        let back = pair.mainToSecond.inverse
        func stripes(_ image: inout GrayImage, _ lens: Intrinsics, _ origin: SIMD3<Float>, _ turn: (SIMD3<Float>) -> SIMD3<Float>) {
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let ray = turn(lens.ray(Float(x), Float(y)))
                    let hit = origin + ray * ((3 - origin.z) / ray.z)
                    image.pixels[y * image.width + x] = 120 + 60 * sin((hit.x + hit.y) / 3 * 2800 * 0.3)
                }
            }
        }
        stripes(&pair.main, lens, .zero) { $0 }
        stripes(&pair.second, pair.secondIntrinsics, back.t) { back.rotate($0) }
        #expect(StereoMatcher().match(pair) == .failure(.repetitive))
    }
}

struct RangeMathTests {
    @Test func stereoErrorGrowsWithTheSquareOfDistance() throws {
        let near = try #require(RangeMath.stereo(inverse: 0.2, matchingError: 0, baseline: 0.02, isCalibrated: true))
        let far = try #require(RangeMath.stereo(inverse: 0.1, matchingError: 0, baseline: 0.02, isCalibrated: true))
        #expect(abs(near.distance - near.low - 0.18) < 0.02)
        #expect(abs(far.distance - far.low - 0.7) < 0.05)
        let tooFar = try #require(RangeMath.stereo(inverse: 0.005, matchingError: 0, baseline: 0.02, isCalibrated: true))
        #expect(tooFar.high == nil && tooFar.text.hasPrefix("> "))
        #expect(RangeMath.stereo(inverse: -1, matchingError: 0, baseline: 0.02, isCalibrated: true) == nil)
    }

    @Test func sizeAndTiltFollowGeometry() throws {
        // 2 m that fills half of a 90° view, whose edges are 2 m apart at 1 m.
        #expect(abs(try #require(RangeMath.size(height: 2, share: 0.5, fieldOfView: 90)).distance - 2) < 1e-9)
        #expect(abs(try #require(RangeMath.size(height: 2, share: 0.5, fieldOfView: 90, zoom: 3)).distance - 6) < 1e-9)
        #expect(abs(try #require(RangeMath.tilt(phoneHeight: 1.5, down: 45)).distance - 1.5) < 1e-9)
        #expect(RangeMath.tilt(phoneHeight: 1.5, down: -5) == nil)
        // Upright the back camera looks at the horizon. Screen up it looks straight down.
        #expect(abs(RangeMath.angleBelowHorizon(gravityX: 0, y: -1, z: 0)) < 1e-9)
        #expect(abs(RangeMath.angleBelowHorizon(gravityX: 0, y: 0, z: -1) - 90) < 1e-9)
    }

    @Test func distancesReadNaturally() {
        #expect(RangeEstimate(distance: 0.634, error: 0.01).text == "63 cm")
        #expect(RangeEstimate(distance: 12.34, error: 1).rangeText == "Likely 11.3 m to 13.3 m")
    }
}

struct PulseTests {
    @Test(arguments: [48.0, 72, 110, 165])
    func findsTheRate(rate: Double) throws {
        var estimator = PulseEstimator()
        for frame in 0..<300 {
            let time = Double(frame) / 30 + Double.random(in: -0.004...0.004)
            let phase = 2 * .pi * rate / 60 * time
            // A pulse has a second, smaller bump, and breathing moves the whole level.
            let pulse = sin(phase) + 0.45 * sin(2 * phase + 0.8)
            estimator.add(180 + 6 * sin(time * 1.4) + pulse + Double.random(in: -0.4...0.4), at: time)
        }
        let estimate = estimator.estimate()
        let result = try #require(estimate)
        #expect(abs(result.beatsPerMinute - rate) < 3, "\(result)")
    }

    @Test func noiseHasNoRate() {
        var estimator = PulseEstimator()
        for frame in 0..<300 { estimator.add(Double.random(in: 100...110), at: Double(frame) / 30) }
        let estimate = estimator.estimate()
        #expect(estimate == nil)
    }
}

struct SprintTests {
    private let zero = Date(timeIntervalSinceReferenceDate: 0)

    @Test(arguments: [0.0, 0.3, 0.7])
    func timesAnEvenLaunch(offset: Double) throws {
        // 4 m/s² reaches 100 km/h after 6.94 s, whenever GPS happens to look.
        var timer = SprintTimer(target: 100 / 3.6)
        for second in 0..<14 {
            let time = Double(second)
            timer.add(speed: max(0, (time - 3 - offset) * 4), at: zero.addingTimeInterval(time))
        }
        guard case .finished(let seconds) = timer.phase else { Issue.record("\(timer.phase)"); return }
        #expect(abs(seconds - 100 / 3.6 / 4) < 0.15)
    }

    @Test func onlyTimesFromStandstill() {
        var timer = SprintTimer(target: 20)
        for second in 0..<10 { timer.add(speed: 5 + Double(second) * 3, at: zero.addingTimeInterval(Double(second))) }
        #expect(timer.phase == .waitingForStop)
    }

    @Test func stoppingAgainCancelsTheRun() {
        var timer = SprintTimer(target: 20)
        for (second, speed) in [0.0, 4, 8, 3, 0].enumerated() {
            timer.add(speed: speed, at: zero.addingTimeInterval(Double(second)))
        }
        #expect(timer.phase == .ready)
    }

    @Test func aLongGapInGPSCancelsTheRun() {
        var timer = SprintTimer(target: 20)
        for (time, speed) in [(0.0, 0.0), (1, 4), (2, 8), (9, 30)] { timer.add(speed: speed, at: zero.addingTimeInterval(time)) }
        #expect(timer.phase == .waitingForStop)
    }

    @Test func forceFollowsTheCarNotThePhone() {
        // Upright, leaning back 20°. The back of the phone looks ahead.
        let lean = 20 * Double.pi / 180
        let upright = CarForce(
            acceleration: Vector(x: 0.2, y: -0.5 * sin(lean), z: -0.5 * cos(lean)),
            gravity: Vector(x: 0, y: -cos(lean), z: sin(lean)))
        #expect(abs(upright.right - 0.2) < 1e-9)
        #expect(abs(upright.forward - 0.5) < 1e-6, "\(upright)")
        let flat = CarForce(acceleration: Vector(x: 0.1, y: 0.4, z: 0.3), gravity: Vector(x: 0, y: 0, z: -1))
        #expect(abs(flat.forward - 0.4) < 1e-9 && abs(flat.right - 0.1) < 1e-9)
    }
}

struct LightAndSoundTests {
    @Test func sunnySixteen() throws {
        // Full sun: f/16 at 1/100 s and ISO 100 is about EV 15, or roughly 80,000 lux.
        let value = try #require(LightMath.exposureValue(aperture: 16, duration: 0.01, iso: 100, offset: 0))
        #expect(abs(value - 14.64) < 0.01)
        #expect((50_000...100_000).contains(LightMath.lux(exposureValue: value)))
    }

    @Test func namesNotes() {
        #expect(SpectrumMath.note(440) == "A4")
        #expect(SpectrumMath.note(261.6) == "C4")
        #expect(SpectrumMath.note(46.25) == "F♯1")
    }

    @Test func findsAToneBetweenBins() throws {
        var decibels = [Float](repeating: -90, count: 2048)
        (decibels[92], decibels[93], decibels[94], decibels[95]) = (-50, -31, -30, -48)
        let peak = try #require(SpectrumMath.peak(decibels, binWidth: 10))
        #expect((930...940).contains(peak))
        #expect(SpectrumMath.peak([Float](repeating: -60, count: 2048), binWidth: 10) == nil)
        let bars = SpectrumMath.bars(decibels, binWidth: 10, count: 40)
        #expect(bars.firstIndex(of: bars.max()!) == Int(SpectrumMath.position(of: 935) * 40))
    }
}

struct RecordingFileTests {
    @Test func readsBackWhatItWrote() {
        let text = RecordingFile.header(["Speed, GPS (km/h)", "Activity"])
            + RecordingFile.line(date: "2026-12-27 10:00:00.0", seconds: 0, values: ["12.5", "In a vehicle, stopped"])
            + RecordingFile.line(date: "2026-12-27 10:00:00.1", seconds: 0.1, values: ["", "Said \"hi\""])
        let file = RecordingFile(text)
        #expect(file.times == [0, 0.1])
        #expect(file.columns.map(\.name) == ["Speed, GPS (km/h)", "Activity"])
        #expect(file.columns[0].values == [12.5, nil])
        #expect(!file.columns[1].hasNumbers)
        // The app was closed while writing the last line.
        #expect(RecordingFile(text + "2026-12-27 10:0").times.count == 2)
        #expect(RecordingFile(String(text.dropLast(5))).times.count == 1)
    }

    @Test func graphsKeepSpikes() {
        var text = RecordingFile.header(["A"])
        for index in 0..<5000 { text += RecordingFile.line(date: "", seconds: Double(index), values: [index == 3210 ? "99" : "1"]) }
        let file = RecordingFile(text)
        let points = file.points(of: file.columns[0])
        #expect(points.count <= 610)
        #expect(points.contains { $0.time == 3210 && $0.value == 99 })
    }
}

struct SpeckCounterTests {
    private let width = 200
    private let height = 150

    /// Dark pictures with noise and one bad pixel that is always bright.
    private func picture(specks: [Int] = [], light: UInt8 = 0) -> [UInt8] {
        var pixels = (0..<width * height).map { _ in UInt8.random(in: 1...9) + light }
        pixels[777] = 200
        for index in specks { pixels[index] = 80 }
        return pixels
    }

    private func learned(_ time: inout Double) -> SpeckCounter {
        var counter = SpeckCounter(width: width, height: height)
        for _ in 0..<SpeckCounter.learningFrames { add(picture(), to: &counter, &time) }
        return counter
    }

    private func add(_ pixels: [UInt8], to counter: inout SpeckCounter, _ time: inout Double) {
        time += 0.3
        counter.add(pixels, rowBytes: width, at: time)
    }

    @Test func ignoresNoiseAndBadPixels() {
        var time = 0.0
        var counter = learned(&time)
        #expect(counter.state.phase == .counting)
        for _ in 0..<200 { add(picture(), to: &counter, &time) }
        #expect(counter.state.count == 0)
        #expect(abs(counter.state.seconds - 60) < 0.01)
    }

    @Test func countsSpecksOnce() throws {
        var time = 0.0
        var counter = learned(&time)
        // Two neighbors are one speck, and a pixel that keeps lighting up is a bad one.
        add(picture(specks: [10_050, 10_051, 20_100]), to: &counter, &time)
        #expect(counter.state.count == 2)
        add(picture(specks: [20_100]), to: &counter, &time)
        #expect(counter.state.count == 2)
        add(picture(specks: [5_000]), to: &counter, &time)
        #expect(counter.state.count == 3)
        #expect(counter.state.rate == nil)
        for _ in 0..<200 { add(picture(), to: &counter, &time) }
        #expect(abs(try #require(counter.state.rate).perMinute - 3) < 0.1)
    }

    @Test func pausesWhenLightGetsIn() {
        var time = 0.0
        var counter = learned(&time)
        add(picture(specks: [5_000]), to: &counter, &time)
        let before = counter.state
        add(picture(light: 60), to: &counter, &time)
        #expect(counter.state.phase == .uncovered)
        // A faint leak lights up many places at once.
        add(picture(specks: Array(stride(from: 0, to: 30_000, by: 1_010))), to: &counter, &time)
        #expect(counter.state.count == before.count)
        #expect(counter.state.seconds == before.seconds)
    }

    @Test func learnsOnlyInTheDark() {
        var time = 0.0
        var counter = SpeckCounter(width: width, height: height)
        for _ in 0..<50 { add(picture(), to: &counter, &time) }
        add(picture(light: 100), to: &counter, &time)
        add(picture(), to: &counter, &time)
        #expect(counter.state.phase == .learning(1 / Double(SpeckCounter.learningFrames)))
    }
}
