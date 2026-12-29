import Foundation
import Testing

@testable import ShowMyMeet

struct SummarizerTests {
    private static let oleg = UUID()
    private static let said: [(Author, String)] = [
        (.me, "Олег, починишь авторизацию на сервере завтра?"), (.speaker(oleg), "Да, завтра починю авторизацию."),
        (.me, "А я сегодня пришлю отчёт по нагрузке."), (.speaker(oleg), "Договорились, запускаем во вторник."),
        (.me, "Кто напишет инструкцию для поддержки?"), (.speaker(oleg), "Не решили, вернёмся в следующий раз."),
    ]

    private static func text(_ said: [(Author, String)] = said) -> SummaryText {
        SummaryText(
            said.enumerated().map { index, line in
                let start = Double(index) * 20
                return TranscriptLine(
                    track: .app, phrase: TranscriptPhrase(start: start, end: start + 5, text: line.1), author: line.0)
            }
        ) { _ in "Олег" }
    }

    @Test func findsWhatTheMeetingCameTo() async throws {
        var fake = FakeSummaries()
        fake.tasks = [
            "Олег": [.init(title: "починить авторизацию на сервере.", due: "завтра", lines: [1, 2])],
            "Я": [.init(title: "Прислать отчёт по нагрузке", due: "сегодня", lines: [3])],
        ]
        fake.decisions = [("Запускаем во вторник", [4])]
        fake.questions = [("Кто напишет инструкцию для поддержки", [5])]
        let model = fake.model
        let draft = try await Summarizer(model: model).summarize(Self.text())
        #expect(draft.gist == "Суть.")
        #expect(draft.tasks.map(\.title) == ["Прислать отчёт по нагрузке", "Починить авторизацию на сервере"])
        #expect(draft.tasks.map(\.author) == ["Я", "Олег"])
        #expect(draft.tasks.map(\.due) == ["сегодня", "завтра"])
        #expect(draft.tasks.last?.remarks == [0, 1])
        #expect(draft.decisions == [SummaryDraft.Point(text: "Запускаем во вторник", remarks: [3])])
        #expect(draft.questions.map(\.remarks) == [[4]])
        #expect(model.requests.allSatisfy { $0.grammar != nil }, "every answer has a form")
    }

    @Test func leavesOutWhatWasNotSaid() async throws {
        var fake = FakeSummaries()
        fake.tasks = [
            "Олег": [
                .init(title: "Починить авторизацию", due: "сегодня вечером", lines: [2]),
                .init(title: "Починить авторизацию сервера", lines: [2]),
                .init(title: "Помыть машину", lines: [2]), .init(title: "Нет такой реплики", lines: [99]),
            ]
        ]
        fake.decisions = [("Починить авторизацию завтра", [2]), ("Запускаем во вторник", [4]), ("Без места", [])]
        fake.questions = [("Почему сервер не отвечает на запросы", [1])]
        fake.refused = ["машину"]
        let draft = try await Summarizer(model: fake.model).summarize(Self.text())
        #expect(draft.tasks.map(\.title) == ["Починить авторизацию"])
        #expect(draft.tasks.first?.due == nil, "nobody said today evening")
        #expect(draft.decisions.map(\.text) == ["Запускаем во вторник"], "a task is not a decision as well")
        #expect(draft.questions.isEmpty, "these words were not said")
    }

    @Test func aChatHasNoOpenQuestions() async throws {
        var fake = FakeSummaries()
        fake.questions = [("Кто напишет инструкцию для поддержки", [5])]
        #expect(try await Summarizer(model: fake.model).summarize(Self.text()).questions.isEmpty)
    }

    @Test func aLongMeetingIsReadInPartsAndSummedUpOnce() async throws {
        let filler = String(repeating: "разговор о разном ", count: 20)
        let lines = (0..<60).map { index in Self.said[index % 6] }.map { ($0.0, "\($0.1) \(filler)") }
        var fake = FakeSummaries()
        fake.tasks = ["Олег": [.init(title: "Починить авторизацию", lines: [2, 20, 40])]]
        let model = fake.model
        let steps = Counter()
        let draft = try await Summarizer(model: model).summarize(Self.text(lines)) { _ in await steps.add() }
        #expect(draft.tasks.count == 1, "the same task in several parts is one")
        #expect(model.requests.count { $0.instructions == SummaryPrompt.people } > 2)
        let gists = model.requests.filter { $0.question == SummaryPrompt.gist }
        #expect(gists.count == 1)
        #expect(gists.first?.text.contains("Олег говорит") == true, "made of the notes of all parts")
        #expect(await steps.count > 3)
    }

    @Test func namesCannotBreakTheForm() {
        let form = SummaryPrompt.peopleForm(["Олег \"Кот\" \\ Иванов", "Две\nстроки"])
        #expect(form.contains(#"\"who\": \"Олег \\\"Кот\\\" \\\\ Иванов\""#))
        #expect(form.contains(#"\"Две строки\""#))
    }

    /// The engine must understand every form the app asks with.
    @Test func theEngineKnowsTheForms() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).gguf")
        try TinyLanguageModel.file().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = LanguageEngine(file: url, usesGPU: false)
        for form in [
            SummaryPrompt.peopleForm(["Я", "Олег \"Кот\" \\ Иванов"]), SummaryPrompt.outcomeForm,
            SummaryPrompt.checkForm, SummaryPrompt.gistForm,
        ] {
            _ = try await engine.answer(
                LanguageRequest(instructions: "", text: "", grammar: form, longestAnswer: 60))
        }
        await engine.unload()
    }
}

private actor Counter {
    private(set) var count = 0
    func add() { count += 1 }
}
