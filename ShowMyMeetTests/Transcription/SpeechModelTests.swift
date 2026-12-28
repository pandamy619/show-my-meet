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

    @Test(.timeLimit(.minutes(2)))
    func theLastWordComesWhileThePauseLasts() async throws {
        let sound = try await SyntheticVoice.speak("Мы закончили проверку")
        let model = try #require(SpeechModel(bundle: .main))
        let transcriber = try await model.transcriber()
        // Two seconds as a microphone hears an empty room.
        let room = (0..<32_000).map { Float(($0 * 7919) % 1000) / 1_000_000 - 0.0005 }
        let words = try await transcriber.append(sound + room)
        #expect(words.map(\.text).joined(separator: " ").contains("проверку"), "\(words.map(\.text))")
    }

    @Test(.timeLimit(.minutes(2)))
    func piecesOfAnySizeGiveTheSameWords() async throws {
        let sound = try await SyntheticVoice.speak("Отчёт будет готов к четвергу, осталось проверить базу.")
        let model = try #require(SpeechModel(bundle: .main))
        var texts: Set<String> = []
        for size in [700, 1600, sound.count] {
            let transcriber = try await model.transcriber()
            var words: [RecognizedWord] = []
            for start in stride(from: 0, to: sound.count, by: size) {
                words += try await transcriber.append(Array(sound[start..<min(start + size, sound.count)]))
            }
            words += try await transcriber.finish()
            #expect(zip(words, words.dropFirst()).allSatisfy { $0.start <= $1.start })
            texts.insert(words.map(\.text).joined(separator: " "))
        }
        #expect(texts.count == 1, "\(texts)")
        #expect(texts.first?.contains("четвергу") == true)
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
