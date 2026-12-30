import Foundation
import Testing

@testable import ShowMyMeet

@MainActor
struct GivingTasksTests {
    @Test func aTaskIsGivenToSomeoneElse() async throws {
        let library = try TemporaryLibrary()
        let (store, id) = (library.store, UUID())
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        let line = TranscriptLine(track: .app, phrase: TranscriptPhrase(start: 0, end: 1, text: "Кто-нибудь пришлёт?"))
        try await store.addPhrases([line], to: id)
        try await store.setSpeakers(SpeakerLabels([line], heard: .turns([[1, 0]], at: [line]), known: []), of: id)
        let speaker = try #require(try await store.speakers(of: id).first)
        let task = MeetingTask(
            meetingID: id, title: "Прислать отчёт", assignee: .me, isAssigneeSure: false, dueText: "завтра",
            dueDate: .start, start: 0)
        try await store.saveSummary(MeetingSummary(model: "qwen3:14b", madeAt: .start), tasks: [task], of: id)
        let defaults = try #require(UserDefaults(suiteName: library.folder.path))
        let center = SummaryCenter(store: store, models: ModelChoice(defaults: defaults, memory: 36 << 30))
        await center.loadTasks()

        // The first is who has it already: now it is sure.
        for person in [.me, .other("Иван"), .speaker(speaker.id, name: speaker.displayName), .nobody] as [Assignee] {
            await center.give(try #require(center.tasks.first), to: person)
            let given = try #require(try await store.tasks().first)
            #expect(given.assignee == person)
            #expect(given.isAssigneeSure)
            #expect(given.isEdited, "a new summary leaves it alone")
            #expect(given.title == task.title && given.dueText == task.dueText && given.dueDate == task.dueDate)
        }
    }

    @Test func aNameTypedOnceIsOfferedForTheOtherTasks() async throws {
        let library = try TemporaryLibrary()
        let (store, id) = (library.store, UUID())
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        let people: [Assignee] = [.other("Ирина"), .other("ирина"), .me, .nobody]
        try await store.saveSummary(
            MeetingSummary(model: "qwen3:14b", madeAt: .start),
            tasks: people.enumerated().map { index, person in
                MeetingTask(meetingID: id, title: "Task \(index)", assignee: person, start: Double(index))
            }, of: id)
        let files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
        let transcripts = TranscriptionCenter(recognizer: nil, store: store, files: files)
        let speakers = SpeakerCenter(model: nil, store: store, files: files, transcripts: transcripts)
        let defaults = try #require(UserDefaults(suiteName: library.folder.path))
        let center = SummaryCenter(store: store, models: ModelChoice(defaults: defaults, memory: 36 << 30))
        await center.loadTasks()
        let meeting = try #require(try await store.meetings().first)
        #expect(TaskPeople(meeting, speakers, center).known == ["Ирина"])
    }
}
