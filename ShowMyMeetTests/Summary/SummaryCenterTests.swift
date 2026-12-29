import Foundation
import Synchronization
import Testing

@testable import ShowMyMeet

@MainActor
struct SummaryCenterTests {
    private let library: TemporaryLibrary
    private let models: ModelChoice
    private let model: SwappableModel
    private var store: LibraryStore { library.store }

    init() throws {
        library = try TemporaryLibrary()
        let model = SwappableModel()
        self.model = model
        let defaults = try #require(UserDefaults(suiteName: library.folder.path))
        models = ModelChoice(defaults: defaults, memory: 36 << 30) { _ in model }
    }

    private func center(withModel: Bool = true) throws -> SummaryCenter {
        if withModel {
            try FakeOllama.add("qwen3:14b", to: library.folder)
            models.choose(library.folder)
        }
        return SummaryCenter(
            store: store, models: models, now: { .start }, pause: { try await Task.sleep(for: .milliseconds(1)) })
    }

    /// Two voices and the owner.
    private func meeting() async throws -> UUID {
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        try await store.setStatus(.completed, of: id)
        let said: [(Track, String)] = [
            (.microphone, "Починишь авторизацию на сервере завтра?"), (.app, "Да, завтра починю авторизацию."),
            (.microphone, "А я пришлю отчёт по нагрузке."), (.app, "Запускаем во вторник, договорились."),
        ]
        let lines = said.enumerated().map { index, line in
            TranscriptLine(
                track: line.0,
                phrase: TranscriptPhrase(start: Double(index) * 20, end: Double(index) * 20 + 5, text: line.1))
        }
        try await store.addPhrases(lines.filter { $0.track == .microphone }, to: id)
        let others = lines.filter { $0.track == .app }
        try await store.setSpeakers(
            SpeakerLabels(others, heard: .turns([[1, 0], [0, 1]], at: others), known: []), of: id)
        return id
    }

    private var found: FakeSummaries {
        var fake = FakeSummaries()
        let first = String(localized: "Speaker \(1)")
        fake.tasks = [
            first: [.init(title: "Починить авторизацию", due: "завтра", lines: [2])],
            "Я": [.init(title: "Прислать отчёт по нагрузке", lines: [3])],
        ]
        fake.decisions = [("Запускаем во вторник", [4])]
        fake.gist = "\(first) чинит авторизацию."
        return fake
    }

    @Test func aMeetingIsSummedUpWhenItIsSettled() async throws {
        let id = try await meeting()
        model.use(found)
        let center = try center()
        await center.meetingSettled(id)
        await center.waitUntilIdle()
        #expect(center.work[id] == nil)
        let summary = try #require(center.summaries[id])
        #expect(summary.model == "qwen3:14b")
        #expect(summary.decisions == [MeetingSummary.Point(text: "Запускаем во вторник", start: 60)])
        let speakers = try await store.speakers(of: id)
        let tasks = center.tasks(of: id)
        #expect(tasks.map(\.title) == ["Починить авторизацию", "Прислать отчёт по нагрузке"])
        #expect(tasks[0].assignee == .speaker(speakers[0].id, name: speakers[0].displayName))
        #expect(tasks[0].dueText == "завтра")
        #expect(tasks[0].dueDate == DueDate.date("завтра", from: .start))
        #expect(tasks[0].start == 20)
        #expect(tasks[0].isAssigneeSure)
        #expect(tasks[1].assignee == .me)
        #expect(model.timesUnloaded == 1, "the memory is given back")

        // A name given later is in the text and the tasks.
        try await store.nameSpeaker(speakers[0].id, "Олег", remembersVoice: false)
        #expect(summary.named(try await store.speakers(of: id)).gist == "Олег чинит авторизацию.")
        await center.loadTasks()
        #expect(center.tasks(of: id)[0].assignee.name == "Олег")
        // It outlives the app, and is not made a second time by itself.
        #expect(try await library.reopened().summary(of: id) == summary)
        #expect(try await library.reopened().tasks().count == 2)
        let asked = model.requests
        await center.meetingSettled(id)
        await center.waitUntilIdle()
        #expect(model.requests == asked)
    }

    @Test func aNewSummaryLeavesTheOwnersTasksAlone() async throws {
        let id = try await meeting()
        model.use(found)
        let center = try center()
        await center.make(id)
        await center.waitUntilIdle()
        var edited = center.tasks(of: id)[0]
        edited.title = "Проверить вход на сервер"
        edited.assignee = .other("Иван")
        edited.dueDate = nil
        await center.change(edited)
        await center.setStatus(.dismissed, of: center.tasks(of: id)[1])

        var again = found
        again.tasks["Я"]?.append(.init(title: "Запустить сервер", lines: [4]))
        again.gist = "Новая суть."
        model.use(again)
        await center.make(id)
        await center.waitUntilIdle()
        #expect(center.summaries[id]?.gist == "Новая суть.")
        let tasks = center.tasks(of: id)
        let titles = Set(tasks.map(\.title))
        #expect(titles == ["Запустить сервер", "Проверить вход на сервер", "Прислать отчёт по нагрузке"])
        let kept = try #require(tasks.first { $0.id == edited.id })
        #expect(kept.isEdited)
        #expect(kept.assignee == .other("Иван"))
        #expect(tasks.first { $0.title == "Прислать отчёт по нагрузке" }?.status == .dismissed)
        await center.setStatus(.done, of: kept)
        #expect(center.tasks(of: id).first { $0.id == kept.id }?.status == .done)
    }

    /// The owner need not have said it: they were asked, and the check came to them as well.
    @Test func theOwnerIsSureToDoWhatTheyWereAskedFor() async throws {
        let id = try await meeting()
        var fake = found
        fake.owned = [
            .init(title: "Присмотреться к серверу", lines: [2]), .init(title: "Запустить обновление", lines: [4]),
        ]
        let first = String(localized: "Speaker \(1)")
        fake.assigned = ["обновление": first]
        model.use(fake)
        let center = try center()
        await center.make(id)
        await center.waitUntilIdle()
        let tasks = center.tasks(of: id)
        let asked = try #require(tasks.first { $0.title == "Присмотреться к серверу" })
        #expect(asked.assignee == .me)
        #expect(asked.isAssigneeSure)
        let doubtful = try #require(tasks.first { $0.title == "Запустить обновление" })
        #expect(doubtful.assignee == .me)
        #expect(!doubtful.isAssigneeSure, "the check came to someone else")
    }

    @MainActor
    private final class Recorder {
        var isRecording = true
    }

    @Test func aRecordingComesFirst() async throws {
        let id = try await meeting()
        model.use(found)
        let center = try center()
        let recorder = Recorder()
        center.isBusy = { recorder.isRecording }
        await center.make(id)
        try await Task.sleep(for: .milliseconds(20))
        #expect(center.work[id] == .waiting)
        #expect(model.requests.isEmpty)

        // A call that begins in the middle stops the model, and it starts over afterwards.
        model.waits(true)
        recorder.isRecording = false
        while model.requests.isEmpty {
            try await Task.sleep(for: .milliseconds(1))
        }
        recorder.isRecording = true
        while center.work[id] != .waiting {
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(try await store.summary(of: id) == nil)
        #expect(try await store.meetingsAwaitingSummary() == [id], "the next launch would go on")
        model.waits(false)
        recorder.isRecording = false
        await center.waitUntilIdle()
        #expect(center.summaries[id] != nil)
        #expect(try await store.meetingsAwaitingSummary().isEmpty)
    }

    @Test func aFailureIsShownAndCanBeTriedAgain() async throws {
        let id = try await meeting()
        let center = try center()
        model.fail(.cannotLoad)
        await center.make(id)
        await center.waitUntilIdle()
        #expect(center.work[id] == .failed(.cannotLoad))
        #expect(try await store.meetingsAwaitingSummary().isEmpty, "not at every launch")
        model.use(found)
        await center.make(id)
        await center.waitUntilIdle()
        #expect(center.work[id] == nil)
        #expect(center.summaries[id] != nil)
    }

    @Test func withoutAModelNothingHappens() async throws {
        let id = try await meeting()
        let center = try center(withModel: false)
        await center.meetingSettled(id)
        await center.make(id)
        #expect(center.work.isEmpty)
        #expect(try await store.meetingsAwaitingSummary().isEmpty)
    }

    @Test func whatTheLastRunDidNotGetToIsMade() async throws {
        let id = try await meeting()
        try await store.setAwaitsSummary(true, id)
        model.use(found)
        let center = try center()
        await center.finishOld()
        await center.waitUntilIdle()
        #expect(center.summaries[id] != nil)
    }

    @Test func aDeletedMeetingTakesItsTasksAlong() async throws {
        let id = try await meeting()
        model.use(found)
        let center = try center()
        await center.make(id)
        await center.waitUntilIdle()
        center.forget(id)
        try await store.deleteMeeting(id)
        #expect(center.tasks.isEmpty)
        #expect(try await store.tasks().isEmpty)

        let next = try await meeting()
        model.waits(true)
        await center.make(next)
        while center.work[next] == .waiting {
            try await Task.sleep(for: .milliseconds(1))
        }
        center.forget(next)
        try await store.deleteMeeting(next)
        await center.waitUntilIdle()
        #expect(center.work.isEmpty)
    }

    @Test func tasksFollowTheirSpeakerThroughMergesAndNewTranscripts() async throws {
        let id = try await meeting()
        model.use(found)
        let center = try center()
        await center.make(id)
        await center.waitUntilIdle()
        let speakers = try await store.speakers(of: id)
        try await store.nameSpeaker(speakers[1].id, "Ирина", remembersVoice: false)
        try await store.mergeSpeaker(speakers[0].id, into: speakers[1].id)
        #expect(try await store.tasks().first?.assignee == .speaker(speakers[1].id, name: "Ирина"))

        let lines = try await store.phrases(of: id).filter { $0.track == .app }
        let renewed = SpeakerLabels(lines, heard: .turns([[1, 0], [1, 0]], at: lines), known: [])
        try await store.renewTranscript(
            of: id, with: RenewedTranscript(own: [], others: renewed, hasSpeakers: true), model: "new")
        let now = try #require(try await store.speakers(of: id).first)
        #expect(now.id != speakers[1].id)
        #expect(try await store.tasks().first?.assignee == .speaker(now.id, name: "Ирина"))
    }

    @Test func tasksAreFilteredAndOrdered() {
        let (meeting, later) = (UUID(), Date.start.addingTimeInterval(200_000))
        func task(_ title: String, _ who: Assignee, _ due: Date? = nil, _ status: TaskStatus = .open) -> MeetingTask {
            MeetingTask(meetingID: meeting, title: title, assignee: who, dueDate: due, start: 0, status: status)
        }
        let all = [
            task("a", .me), task("b", .speaker(UUID(), name: "Олег"), later), task("c", .other("олег"), .start),
            task("d", .me, nil, .done), task("e", .nobody, nil, .dismissed),
        ]
        #expect(all.sorted(by: MeetingTask.order).prefix(2).map(\.title) == ["c", "b"])
        #expect(all.filter(TaskFilter().allows).map(\.title) == ["a", "b", "c"])
        #expect(all.filter(TaskFilter(assignee: .me).allows).map(\.title) == ["a"])
        #expect(all.filter(TaskFilter(assignee: .other("Олег")).allows).map(\.title) == ["b", "c"])
        #expect(all.filter(TaskFilter(isClosed: true).allows).map(\.title) == ["d", "e"])
        #expect(all[2].isOverdue(later))
        #expect(!all[1].isOverdue(later))
        #expect(!all[3].isOverdue(later))
    }
}

/// A model whose answers the test changes on the way.
private final class SwappableModel: LanguageModel {
    private struct State {
        var fake = FakeSummaries().model
        var waits = false
        var error: LanguageModelError?
        var requests: [LanguageRequest] = []
        var unloads = 0
    }

    private let state = Mutex(State())

    var requests: [LanguageRequest] { state.withLock { $0.requests } }
    var timesUnloaded: Int { state.withLock { $0.unloads } }

    func use(_ fake: FakeSummaries) {
        state.withLock {
            $0.fake = fake.model
            $0.error = nil
        }
    }

    func fail(_ error: LanguageModelError) { state.withLock { $0.error = error } }
    func waits(_ waits: Bool) { state.withLock { $0.waits = waits } }

    func answer(_ request: LanguageRequest) async throws -> LanguageAnswer {
        let (fake, error) = state.withLock { state in
            state.requests.append(request)
            return (state.fake, state.error)
        }
        if let error {
            throw error
        }
        while state.withLock({ $0.waits }) {
            try await Task.sleep(for: .milliseconds(1))
        }
        return try await fake.answer(request)
    }

    func unload() async { state.withLock { $0.unloads += 1 } }
}
