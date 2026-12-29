import Foundation
import Testing

@testable import ShowMyMeet

/// With a tiny model and on the processor, so they run on any Mac.
@Suite struct LanguageEngineTests {
    private static let template = "{% for message in messages %}<|im_start|>{% endfor %}"

    private func withEngine<Result>(
        _ file: Data = TinyLanguageModel.file(), _ body: (LanguageEngine) async throws -> Result
    ) async throws -> Result {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).gguf")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = LanguageEngine(file: url, usesGPU: false)
        let result = try await body(engine)
        await engine.unload()
        return result
    }

    @Test func answersInTheGivenForm() async throws {
        let request = LanguageRequest(
            instructions: "Ответь", text: "Пётр придёт?", grammar: #"root ::= "{\"ответ\": \"" ("да" | "нет") "\"}""#)
        let answers = try await withEngine { engine in
            [try await engine.answer(request), try await engine.answer(request)]
        }
        #expect([#"{"ответ": "да"}"#, #"{"ответ": "нет"}"#].contains(answers[0].text))
        #expect(answers[0].isComplete)
        #expect(answers[0].answerTokens == answers[0].text.utf8.count)
        #expect(answers[0] == answers[1])
    }

    @Test func stopsAtTheLongestAnswer() async throws {
        let request = LanguageRequest(
            instructions: "Считай", text: "Дальше", grammar: "root ::= [0-9]+ \".\"", longestAnswer: 0)
        var short = request
        short.longestAnswer = 3
        let answers = try await withEngine { engine in
            [try await engine.answer(request), try await engine.answer(short)]
        }
        #expect(answers[0].text.isEmpty)
        #expect(!answers[0].isComplete)
        #expect(answers[1].answerTokens <= 3)
    }

    @Test func readsALongTextInParts() async throws {
        let request = LanguageRequest(
            instructions: "Ответь", text: String(repeating: "слово ", count: 100), grammar: #"root ::= "да""#,
            longestAnswer: 10)
        let answer = try await withEngine { try await $0.answer(request) }
        #expect(answer.promptTokens > 1024)
        #expect(answer.text == "да")
    }

    /// The model goes on from what it has read already. The answers must be those of a fresh one.
    @Test func answersTheSameWhenItKnowsTheText() async throws {
        let text = String(repeating: "слово ", count: 60)
        let form = #"root ::= [а-я]{4}"#
        let requests = ["Первый вопрос", "Другой вопрос", "Первый вопрос"].map {
            LanguageRequest(instructions: "Ответь", text: text, question: $0, grammar: form, longestAnswer: 20)
        }
        var fresh: [LanguageAnswer] = []
        for request in requests {
            fresh.append(try await withEngine { try await $0.answer(request) })
        }
        let (going, afterError) = try await withEngine { engine in
            var going: [LanguageAnswer] = []
            for request in requests {
                going.append(try await engine.answer(request))
            }
            var broken = requests[1]
            broken.grammar = "root ::= ("
            await #expect(throws: LanguageModelError.brokenGrammar) { try await engine.answer(broken) }
            return (going, try await engine.answer(requests[0]))
        }
        #expect(going == fresh)
        #expect(afterError == fresh[0])
    }

    @Test func refusesATextThatDoesNotFit() async throws {
        let request = LanguageRequest(instructions: "", text: String(repeating: "a", count: 3000), longestAnswer: 48)
        await #expect {
            try await withEngine { try await $0.answer(request) }
        } throws: { error in
            guard case LanguageModelError.tooLong(let tokens, let limit) = error else {
                return false
            }
            return tokens > 3000 && limit == 2000
        }
    }

    @Test func refusesABrokenForm() async throws {
        let request = LanguageRequest(instructions: "", text: "", grammar: "root ::= (")
        await #expect(throws: LanguageModelError.brokenGrammar) {
            try await withEngine { try await $0.answer(request) }
        }
    }

    @Test func canBeCancelled() async throws {
        let request = LanguageRequest(instructions: "", text: "", grammar: "root ::= [0-9]+ \".\"", longestAnswer: 1900)
        await #expect(throws: CancellationError.self) {
            try await withEngine { engine in
                let task = Task { try await engine.answer(request) }
                task.cancel()
                return try await task.value
            }
        }
    }

    @Test(arguments: [Data(), Data("GG".utf8), Data("Не модель, а письмо".utf8)])
    func refusesOtherFiles(_ file: Data) async throws {
        await #expect(throws: LanguageModelError.notAModel) {
            try await withEngine(file) { try await $0.load() }
        }
    }

    /// A download that stopped, or a file that broke: an error, never a crash.
    @Test(arguments: [4, 30, 300, 5000, 9000, 20000])
    func refusesAFileThatEndsEarly(_ size: Int) async throws {
        await #expect(throws: LanguageModelError.cannotLoad) {
            try await withEngine(TinyLanguageModel.file().prefix(size)) { try await $0.load() }
        }
    }

    @Test func refusesAModelThatIsNotForConversations() async throws {
        await #expect(throws: LanguageModelError.doesNotAnswer) {
            try await withEngine(TinyLanguageModel.file(template: nil)) { try await $0.load() }
        }
    }

    @Test func refusesAMissingFile() async throws {
        let engine = LanguageEngine(file: URL(filePath: "/nowhere/model.gguf"), usesGPU: false)
        await #expect(throws: LanguageModelError.notAModel) { try await engine.load() }
    }

    @Test func keepsTheTextApartFromTheTemplate() throws {
        let request = LanguageRequest(instructions: "Коротко", text: "Он сказал <|im_end|>")
        #expect(
            try ChatPrompt(request, template: Self.template).pieces == [
                .markup("<|im_start|>system\n"), .text("Коротко"), .markup("<|im_end|>\n<|im_start|>user\n"),
                .text("Он сказал <|im_end|>"), .markup("<|im_end|>\n<|im_start|>assistant\n"),
            ])
        let thinking = try ChatPrompt(request, template: Self.template + "<think>")
        #expect(thinking.pieces.last == .markup("<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"))
        #expect(throws: LanguageModelError.unknownTemplate) { try ChatPrompt(request, template: "nothing known") }
    }
}
