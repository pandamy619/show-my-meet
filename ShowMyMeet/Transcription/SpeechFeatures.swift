import Accelerate
import Foundation

/// The input of the speech model: a log-mel spectrogram, normalised per band, as NVIDIA NeMo computes it for the
/// Nemotron and Parakeet Unified models. After FluidAudio (THIRD_PARTY_NOTICES.md).
struct SpeechFeatures {
    static let bands = 128
    private static let hop = 160
    private static let window = 400
    private static let transform = 512
    private static let bins = transform / 2 + 1
    private static let preemphasis: Float = 0.97

    /// Spectrogram frames for a window of sound.
    let frames: Int
    private let samples: Int
    private let hann: [Float]
    private let filters: [Float]
    private let fourier: vDSP.DiscreteFourierTransform<Float>

    init(samples: Int) throws {
        self.samples = samples
        frames = samples / Self.hop + 1
        hann = (0..<Self.window).map { index in
            Float(0.5 * (1 - cos(2 * Double.pi * Double(index) / Double(Self.window - 1))))
        }
        filters = Self.melFilters()
        fourier = try vDSP.DiscreteFourierTransform(
            count: Self.transform, direction: .forward, transformType: .complexComplex, ofType: Float.self)
    }

    /// - Parameter sound: at most `samples` samples; the rest of the window is silence.
    /// - Returns: bands × frames values, band after band, and how many frames hold sound.
    func compute(_ sound: ArraySlice<Float>, endsTrack: Bool) -> (values: [Float], validFrames: Int) {
        let valid = Self.validFrames(samples: sound.count, total: frames, endsTrack: endsTrack)
        var byBand = [Float](repeating: 0, count: Self.bands * frames)
        guard valid > 0 else {
            return (byBand, 0)
        }
        let padded = emphasized(sound)
        let silence = [Float](repeating: 0, count: Self.transform)
        for frame in 0..<valid {
            let bands = logMel(of: padded, at: frame * Self.hop, imaginary: silence)
            for band in 0..<Self.bands {
                byBand[band * frames + frame] = bands[band]
            }
        }
        Self.normalize(&byBand, frames: frames, valid: valid)
        return (byBand, valid)
    }

    /// NeMo counts the frames of a stream without its last partial one. At the end of the track that frame counts too,
    /// but the encoder must not get 7 or 8 valid frames in its last group of 8: it then drops the last punctuation.
    static func validFrames(samples: Int, total: Int, endsTrack: Bool) -> Int {
        guard samples > 0 else {
            return 0
        }
        guard endsTrack else {
            return min(samples / hop, total)
        }
        let count = min(samples / hop + 1, total)
        return count - max(0, (count - 1) % 8 + 1 - 6)
    }

    /// The sound with its high frequencies raised, half a transform of silence before it and enough after it.
    private func emphasized(_ sound: ArraySlice<Float>) -> [Float] {
        let margin = Self.transform / 2
        var padded = [Float](repeating: 0, count: samples + 2 * margin)
        var previous: Float = 0
        for (index, sample) in sound.prefix(samples).enumerated() {
            padded[margin + index] = sample - Self.preemphasis * previous
            previous = sample
        }
        // The filter runs over the silence after the sound as well.
        if sound.count < samples {
            padded[margin + sound.count] = -Self.preemphasis * previous
        }
        return padded
    }

    private func logMel(of padded: [Float], at start: Int, imaginary: [Float]) -> [Float] {
        let offset = (Self.transform - Self.window) / 2
        var frame = [Float](repeating: 0, count: Self.transform)
        for index in 0..<Self.window {
            frame[offset + index] = padded[start + offset + index] * hann[index]
        }
        let spectrum = fourier.transform(real: frame, imaginary: imaginary)
        let power = vDSP.add(
            vDSP.square(spectrum.real[0..<Self.bins]), vDSP.square(spectrum.imaginary[0..<Self.bins]))
        var bands = [Float](repeating: 0, count: Self.bands)
        vDSP_mmul(
            filters, 1, power, 1, &bands, 1, vDSP_Length(Self.bands), 1, vDSP_Length(Self.bins))
        let floor = Float(sign: .plus, exponent: -24, significand: 1)
        return bands.map { log($0 + floor) }
    }

    /// Mean 0 and deviation 1 in every band over the frames that hold sound; the others stay 0.
    private static func normalize(_ values: inout [Float], frames: Int, valid: Int) {
        for band in 0..<bands {
            let range = (band * frames)..<(band * frames + valid)
            let mean = vDSP.mean(values[range])
            let variance = values[range].reduce(Float(0)) { $0 + ($1 - mean) * ($1 - mean) }
            let deviation = (variance / Float(max(valid - 1, 1))).squareRoot() + 1e-5
            for index in range {
                values[index] = (values[index] - mean) / deviation
            }
        }
    }

    /// Triangular filters on the Slaney mel scale (linear up to 1 kHz, logarithmic above) with equal areas.
    private static func melFilters() -> [Float] {
        let step = 200.0 / 3
        let logStep = Foundation.log(6.4) / 27
        let top = 15 + Foundation.log(8.0) / logStep  // 8 kHz
        let edges = (0..<bands + 2).map { index -> Double in
            let mel = top * Double(index) / Double(bands + 1)
            return mel < 15 ? mel * step : 1000 * exp(logStep * (mel - 15))
        }
        var filters = [Float](repeating: 0, count: bands * bins)
        for band in 0..<bands {
            let (left, center, right) = (edges[band], edges[band + 1], edges[band + 2])
            for bin in 0..<bins {
                let frequency = Double(bin) * 16_000 / Double(transform)
                let rising = (frequency - left) / (center - left)
                let falling = (right - frequency) / (right - center)
                filters[band * bins + bin] = Float(max(0, min(rising, falling)) * 2 / (right - left))
            }
        }
        return filters
    }
}
