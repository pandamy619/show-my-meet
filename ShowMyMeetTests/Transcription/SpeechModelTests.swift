import AVFoundation
import Foundation
import Testing

@testable import ShowMyMeet

/// The real model in the real app bundle, inside the sandbox, on a voice this Mac makes itself. Skipped where the app
/// was built without the model.
@Suite(.enabled(if: SpeechModel(bundle: .main) != nil))
struct SpeechModelTests {
    @MainActor
    private static func speak(_ text: String) async throws -> [Float] {
        let voice = try #require(AVSpeechSynthesisVoice(language: "ru-RU"))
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
        return samples
    }

    @Test(.timeLimit(.minutes(2)))
    func russianSpeechBecomesText() async throws {
        let sound = try await Self.speak("Добрый день, коллеги. Давайте начнём с релиза.")
        try #require(!sound.isEmpty, "this Mac has no Russian voice")
        let model = try #require(SpeechModel(bundle: .main))
        // Two tracks at once share the model.
        async let one = Self.text(sound, model)
        async let two = Self.text(sound, model)
        let texts = try await [one, two]
        #expect(texts[0] == texts[1])
        for word in ["Добрый", "коллеги", "релиза"] {
            #expect(texts[0].contains(word), "\(texts[0])")
        }
    }

    private static func text(_ sound: [Float], _ model: SpeechModel) async throws -> String {
        let transcriber = try await model.transcriber()
        var words: [RecognizedWord] = []
        for start in stride(from: 0, to: sound.count, by: 1600) {
            words += try await transcriber.append(Array(sound[start..<min(start + 1600, sound.count)]))
        }
        words += try await transcriber.finish()
        return words.map(\.text).joined(separator: " ")
    }
}
