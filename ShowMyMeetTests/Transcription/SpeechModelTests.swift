import Foundation
import Testing

@testable import ShowMyMeet

/// The real model in the real app bundle, inside the sandbox, on a voice this Mac makes itself. Skipped where the app
/// was built without the model.
@Suite(.enabled(if: SpeechModel(bundle: .main) != nil))
struct SpeechModelTests {
    @Test(.timeLimit(.minutes(2)))
    func russianSpeechBecomesText() async throws {
        let sound = try await SyntheticVoice.speak("Добрый день, коллеги. Давайте начнём с релиза.")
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
