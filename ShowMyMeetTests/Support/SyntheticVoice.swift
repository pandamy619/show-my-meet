import AVFoundation
import Testing

@testable import ShowMyMeet

/// Speech made by this Mac, at 16 kHz.
enum SyntheticVoice {
    @MainActor
    static func speak(_ text: String, language: String = "ru-RU") async throws -> [Float] {
        let voice = try #require(AVSpeechSynthesisVoice(language: language))
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let synthesizer = AVSpeechSynthesizer()
        let (chunks, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        synthesizer.write(utterance) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else {
                continuation.finish()
                return
            }
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false)
            guard let format, let float = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
                let converter = AVAudioConverter(from: buffer.format, to: format),
                (try? converter.convert(to: float, from: buffer)) != nil,
                let chunk = AudioChunk(float, time: 0)
            else {
                return
            }
            continuation.yield(chunk)
        }
        var samples: [Float] = []
        var resampler: Resampler?
        for await chunk in chunks {
            let current = try resampler ?? Resampler(from: chunk.sampleRate, to: TrackWriter.sampleRate)
            resampler = current
            samples += try current.convert(chunk.samples)
        }
        try #require(!samples.isEmpty, "this Mac has no such voice")
        return samples
    }
}
