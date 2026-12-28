import Accelerate
import Foundation

/// The input of the speech model: the logarithm of a mel spectrogram, a frame for every 10 ms, as GigaAM computes it.
struct SpeechFeatures {
    static let bands = 64
    private static let hop = 160
    private static let window = 320
    private static let bins = window / 2 + 1

    private let hann: [Float]
    private let filters: [Float]
    private let fourier: vDSP.DiscreteFourierTransform<Float>

    init() throws {
        hann = (0..<Self.window).map { Float(0.5 * (1 - cos(2 * Double.pi * Double($0) / Double(Self.window)))) }
        filters = Self.melFilters()
        fourier = try vDSP.DiscreteFourierTransform(
            count: Self.window, direction: .forward, transformType: .complexComplex, ofType: Float.self)
    }

    /// How much sound it takes to get this many frames.
    static func samples(frames: Int) -> Int {
        (frames - 1) * hop + window
    }

    /// - Returns: bands × frames values, band after band.
    func compute(_ sound: ArraySlice<Float>) -> [Float] {
        let frames = max(0, (sound.count - Self.window) / Self.hop + 1)
        let silence = [Float](repeating: 0, count: Self.window)
        var byFrame: [Float] = []
        byFrame.reserveCapacity(frames * Self.bands)
        for frame in 0..<frames {
            let start = sound.startIndex + frame * Self.hop
            let spectrum = fourier.transform(
                real: vDSP.multiply(sound[start..<(start + Self.window)], hann), imaginary: silence)
            let power = vDSP.add(
                vDSP.square(spectrum.real[0..<Self.bins]), vDSP.square(spectrum.imaginary[0..<Self.bins]))
            var bands = [Float](repeating: 0, count: Self.bands)
            vDSP_mmul(filters, 1, power, 1, &bands, 1, vDSP_Length(Self.bands), 1, vDSP_Length(Self.bins))
            byFrame += vForce.log(vDSP.clip(bands, to: 1e-9...1e9))
        }
        var byBand = [Float](repeating: 0, count: byFrame.count)
        vDSP_mtrans(byFrame, 1, &byBand, 1, vDSP_Length(Self.bands), vDSP_Length(frames))
        return byBand
    }

    /// Triangular filters of equal height on the HTK mel scale, from 0 to 8 kHz.
    private static func melFilters() -> [Float] {
        let top = 2595 * log10(1 + 8000.0 / 700)
        let edges = (0..<bands + 2).map { 700 * (pow(10, top * Double($0) / Double(bands + 1) / 2595) - 1) }
        var filters = [Float](repeating: 0, count: bands * bins)
        for band in 0..<bands {
            let (left, center, right) = (edges[band], edges[band + 1], edges[band + 2])
            for bin in 0..<bins {
                let frequency = Double(bin) * 8000 / Double(bins - 1)
                let rising = (frequency - left) / (center - left)
                let falling = (right - frequency) / (right - center)
                filters[band * bins + bin] = Float(max(0, min(rising, falling)))
            }
        }
        return filters
    }
}
