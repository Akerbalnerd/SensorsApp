import Accelerate
import AVFoundation

/// Splits sound into its frequencies.
final class SpectrumAnalyzer: @unchecked Sendable {
    static let size = 4096
    private static let levels = vDSP_Length(12) // 2 to the power 12 is 4096.

    private let setup: FFTSetup
    private let window: [Float]
    /// Only used by whoever feeds in the sound.
    private var recent = [Float](repeating: 0, count: size)

    init?() {
        guard let setup = vDSP_create_fftsetup(Self.levels, FFTRadix(kFFTRadix2)) else { return nil }
        self.setup = setup
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.size, isHalfWindow: false)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Adds sound and returns the spectrum of the latest part, in decibels below the loudest possible tone.
    func add(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
        recent.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        recent.removeFirst(recent.count - Self.size)
        return decibels(recent)
    }

    func decibels(_ samples: [Float]) -> [Float] {
        precondition(samples.count == Self.size)
        let half = Self.size / 2
        let windowed = vDSP.multiply(samples, window)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                windowed.withUnsafeBytes { bytes in
                    vDSP_ctoz(bytes.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, Self.levels, FFTDirection(kFFTDirection_Forward))
                split.imagp[0] = 0 // Holds the highest frequency, which isn't needed.
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        // A full-strength tone comes out as half the sample count, because the window halves it and this FFT doubles it.
        let full = Float(half) * Float(half)
        return power.map { 10 * log10(max($0 / full, 1e-20)) }
    }
}
