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

    @Test func theOwnersWorkIsAskedForAndComesFirst() async throws {
        var fake = FakeSummaries()
        fake.owned = [.init(title: "Прислать отчёт по нагрузке", due: "сегодня", lines: [3])]
        fake.tasks = [
            "Я": [.init(title: "Прислать отчёт о нагрузке", lines: [3])],
            "Олег": [.init(title: "Починить авторизацию", lines: [2])],
        ]
        let draft = try await Summarizer(model: fake.model).summarize(Self.text())
        #expect(draft.tasks.map(\.title) == ["Прислать отчёт по нагрузке", "Починить авторизацию"])
        #expect(draft.tasks.first?.author == "Я")
        #expect(draft.tasks.first?.due == "сегодня")
    }

    @Test func whoDoesATaskIsAskedAgain() async throws {
        var fake = FakeSummaries()
        fake.tasks = [
            "Олег": [.init(title: "Починить авторизацию", lines: [2]), .init(title: "Прислать отчёт", lines: [3])],
            SummaryPrompt.nobody: [.init(title: "Написать инструкцию для поддержки", lines: [5])],
        ]
        fake.owned = [.init(title: "Посмотреть план сервера", lines: [4])]
        fake.assigned = ["отчёт": SummaryPrompt.owner, "план": "Олег"]
        let tasks = try await Summarizer(model: fake.model).summarize(Self.text()).tasks
        #expect(tasks.map(\.title).first == "Посмотреть план сервера")
        #expect(tasks.map(\.author) == ["Я", "Олег", "Я", nil], "what the owner is asked for stays theirs")
    }

    @Test func theSameWorkInOtherWordsIsOneTask() async throws {
        var fake = FakeSummaries()
        fake.tasks = [
            "Олег": [
                .init(title: "Починить авторизацию", lines: [2]), .init(title: "Разобраться со входом", lines: [2]),
                .init(title: "Перезапустить сервер", lines: [2]),
            ]
        ]
        fake.same = ["Разобраться"]
        let tasks = try await Summarizer(model: fake.model).summarize(Self.text()).tasks
        #expect(tasks.map(\.title) == ["Починить авторизацию", "Перезапустить сервер"])
    }

    @Test func aTaskWithinAnotherPersonsIsKept() async throws {
        var fake = FakeSummaries()
        fake.owned = [.init(title: "Показать демо, если Олег подготовит данные", lines: [1])]
        fake.tasks = [
            "Олег": [.init(title: "Подготовить данные", lines: [2])],
            "Я": [.init(title: "Показать демо", lines: [3])],
        ]
        fake.same = ["Подготовить данные"]
        let tasks = try await Summarizer(model: fake.model).summarize(Self.text()).tasks
        #expect(tasks.map(\.title) == ["Показать демо, если Олег подготовит данные", "Подготовить данные"])
    }

    @Test func aTimeIsKeptInTheWordsItWasSaidIn() async throws {
        let said: [(Author, String)] = [
            (.speaker(Self.oleg), "Починю за два дня."), (.speaker(Self.oleg), "Проект передаём к февралю."),
            (.me, "Хорошо, это займёт пару недель."),
        ]
        var fake = FakeSummaries()
        fake.tasks = [
            "Олег": [
                .init(title: "Починить авторизацию", due: "через два дня", lines: [1]),
                .init(title: "Передать проект к февралю", lines: [1]),
                .init(title: "Написать инструкцию к марту", due: "через две недели", lines: [2]),
            ]
        ]
        let tasks = try await Summarizer(model: fake.model).summarize(Self.text(said)).tasks
        #expect(tasks.map(\.due) == ["за два дня", "к февралю", nil], "nobody said March or two weeks")
    }

    @Test func whatIsDoneThoughtAloudOrAnsweredIsLeftOut() async throws {
        var fake = FakeSummaries()
        fake.tasks = ["Я": [.init(title: "Прислать отчёт", lines: [3])]]
        fake.decisions = [
            ("Запускаем во вторник", [4]), ("Сервер перенесём когда-нибудь", [4]), ("Нужно проверить связь", [4]),
        ]
        fake.questions = [("Кто напишет инструкцию для поддержки", [5]), ("Починишь авторизацию на сервере", [1])]
        fake.refused = ["отчёт", "когда-нибудь", "Починишь"]
        let draft = try await Summarizer(model: fake.model).summarize(Self.text())
        #expect(draft.tasks.isEmpty)
        #expect(draft.decisions.map(\.text) == ["Запускаем во вторник"])
        #expect(draft.questions.map(\.text) == ["Кто напишет инструкцию для поддержки"])
    }

    @Test func aChatHasNeitherQuestionsNorTasks() async throws {
        var fake = FakeSummaries()
        fake.questions = [("Кто напишет инструкцию для поддержки", [5])]
        fake.owned = [.init(title: "Посмотреть на сервер", lines: [1])]
        fake.tasks = [SummaryPrompt.nobody: [.init(title: "Уточнить, кто играет", lines: [5])]]
        let draft = try await Summarizer(model: fake.model).summarize(Self.text())
        #expect(draft.questions.isEmpty)
        #expect(draft.tasks.isEmpty, "nobody who spoke has anything to do")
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
        let notes = model.requests.count { $0.question == SummaryPrompt.partGist }
        #expect(notes > 2)
        let gists = model.requests.filter { $0.question == SummaryPrompt.wholeGist }
        #expect(gists.map(\.text) == [String(repeating: "Суть.\n", count: notes) + "Задача: Починить авторизацию"])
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
            SummaryPrompt.ownedForm, SummaryPrompt.checkTasksForm(["Раз \"два\"", "Три"], ["Я", "Олег"]),
            SummaryPrompt.checkDecisionsForm(["Раз"]), SummaryPrompt.checkQuestionsForm(["Раз"]), SummaryPrompt.yesOrNo,
            SummaryPrompt.gistForm,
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
