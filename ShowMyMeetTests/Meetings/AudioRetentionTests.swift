import Foundation
import Testing

@testable import ShowMyMeet

@MainActor
struct AudioRetentionTests {
    private let library: TemporaryLibrary
    private let files: RecordingFiles
    private let settings: AppSettings
    private var store: LibraryStore { library.store }
    private static let day: TimeInterval = 86_400

    init() throws {
        library = try TemporaryLibrary()
        files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
        settings = AppSettings(defaults: try #require(UserDefaults(suiteName: library.folder.path)))
    }

    /// A meeting that ended so many days ago.
    private func meeting(
        _ daysAgo: Double, in project: UUID? = nil, isFinished: Bool = true, isOver: Bool = true
    ) async throws -> UUID {
        let id = UUID()
        let end = Date.start.addingTimeInterval(-daysAgo * Self.day)
        try await store.addDraft(
            id, app: .telegram, title: "Call", projectID: project, now: end.addingTimeInterval(-60))
        try files.prepare(id)
        for track in Track.allCases {
            try Data(count: 5000).write(to: files.file(track, of: id))
        }
        let line = TranscriptLine(track: .app, phrase: TranscriptPhrase(start: 0, end: 1, text: "text"))
        try await store.addPhrases([line], to: id)
        try await store.setStatus(isOver ? .completed : .recording, of: id, endedAt: isOver ? end : nil)
        if isFinished {
            try await store.setTranscribed(id, by: "m")
            try await store.setSpeakers(SpeakerLabels([line], heard: .turns([[1, 0]], at: [line]), known: []), of: id)
        }
        return id
    }

    private func retention() -> AudioRetention {
        AudioRetention(store: store, files: files, settings: settings, now: { .start })
    }

    @Test func soundIsKeptUntilTheOwnerSaysOtherwise() async throws {
        let old = try await meeting(1000)
        #expect(settings.audioDays == nil)
        await retention().apply()
        #expect(files.hasAudio(of: old))
        #expect(try await retention().expired(after: nil).isEmpty)
    }

    @Test func onlyOldSoundGoesAndTheTextStays() async throws {
        let (old, new) = (try await meeting(31), try await meeting(29))
        let unfinished = try await meeting(31, isFinished: false)
        let running = try await meeting(31, isOver: false)
        let retention = retention()
        #expect(try await retention.expired(after: 30) == [old])
        #expect(try await Set(retention.expired(after: 7)) == [old, new])
        settings.audioDays = 30
        var deleted: [UUID] = []
        retention.onDelete = { deleted.append($0) }
        await retention.apply()
        #expect(deleted == [old])
        #expect(!files.hasAudio(of: old))
        #expect(files.hasAudio(of: new))
        #expect(files.hasAudio(of: unfinished), "its text is not made yet")
        #expect(files.hasAudio(of: running))
        #expect(try await store.phrases(of: old).map(\.phrase.text) == ["text"])
        #expect(try await store.speakers(of: old).count == 1)
        await retention.apply()
        #expect(deleted == [old], "nothing is left to delete")
    }

    @Test func aProjectOverItsLimitLosesTheOldestSound() async throws {
        let (work, home) = (
            try await store.createProject(name: "Work", now: .start),
            try await store.createProject(name: "Home", now: .start)
        )
        var meetings: [UUID] = []
        for days in [4.0, 3, 2, 1] {
            meetings.append(try await meeting(days, in: work.id))
        }
        let elsewhere = try await meeting(9, in: home.id)
        let size = files.size(of: meetings[0])
        let retention = retention()
        await retention.apply()
        #expect(meetings.allSatisfy(files.hasAudio), "no limit was set")
        #expect(try await retention.excess(over: [work.id: size * 4]).isEmpty, "just as much as it may take")
        #expect(try await retention.excess(over: [work.id: size * 2]) == Array(meetings[0..<2]))
        #expect(try await retention.excess(over: [work.id: size * 2 - 1]) == Array(meetings[0..<3]))
        #expect(meetings.allSatisfy(files.hasAudio), "it was only asked")

        try await store.setAudioLimit(size * 2, of: [work.id])
        var deleted: [UUID] = []
        retention.onDelete = { deleted.append($0) }
        await retention.apply()
        #expect(deleted == Array(meetings[0..<2]))
        #expect(meetings.map(files.hasAudio) == [false, false, true, true])
        #expect(files.hasAudio(of: elsewhere), "the other project has no limit")
        #expect(try await store.phrases(of: meetings[0]).map(\.phrase.text) == ["text"])
        await retention.apply()
        #expect(deleted.count == 2)
    }

    @Test func soundThatIsStillNeededStaysButCounts() async throws {
        let work = try await store.createProject(name: "Work", now: .start)
        let unfinished = try await meeting(3, in: work.id, isFinished: false)
        let old = try await meeting(2, in: work.id)
        let new = try await meeting(1, in: work.id)
        let running = try await meeting(0, in: work.id, isOver: false)
        try await store.setAudioLimit(files.size(of: old) * 3, of: [work.id])
        await retention().apply()
        #expect([unfinished, old, new, running].map(files.hasAudio) == [true, false, true, true])
    }

    @Test func eachChosenProjectHasTheLimit() async throws {
        let inbox = try await store.inbox(now: .start)
        let work = try await store.createProject(name: "Work", now: .start)
        let home = try await store.createProject(name: "Home", now: .start)
        let (one, other) = (try await meeting(1, in: work.id), try await meeting(1))
        let model = LibraryModel(store: store, files: files)
        let retention = retention()
        model.onAudioLimit = { await retention.apply() }
        await model.setAudioLimit(files.size(of: one), of: [work.id, inbox.id])
        #expect(files.hasAudio(of: one) && files.hasAudio(of: other), "each takes as much as it may")
        #expect(
            try await library.reopened().projects().filter { $0.audioLimit != nil }.map(\.id) == [inbox.id, work.id])
        await model.setAudioLimit(1, of: [work.id])
        #expect(!files.hasAudio(of: one))
        #expect(files.hasAudio(of: other))
        await model.setAudioLimit(nil, of: [work.id, inbox.id])
        #expect(model.projects.allSatisfy { $0.audioLimit == nil })
        #expect(model.projects.contains { $0.id == home.id })
        #expect(!model.hasFailed)
    }

    @Test func theFieldShowsTheLimitTheProjectsShare() {
        func project(_ gigabytes: Int64?) -> Project {
            Project(
                id: UUID(), name: "a", color: .gray, isInbox: false,
                audioLimit: gigabytes.map { $0 * AudioLimitSheet.gigabyte })
        }
        let projects = [project(5), project(5), project(7), project(nil)]
        func shared(_ chosen: Int...) -> String {
            AudioLimitSheet.shared(Set(chosen.map { projects[$0].id }), projects)
        }
        #expect(shared(0) == "5")
        #expect(shared(0, 1) == "5")
        #expect([shared(), shared(3), shared(0, 2), shared(0, 3)] == ["", "", "", ""])
    }

    @Test func aLimitIsAWholeNumberOfGigabytes() {
        #expect(AudioLimitSheet.limit(" 5 ") == .some(5_000_000_000))
        #expect(AudioLimitSheet.limit(" ") == .some(nil), "no limit")
        for wrong in ["0", "-1", "1,5", "five", "99999999999999"] {
            #expect(AudioLimitSheet.limit(wrong) == nil)
        }
    }

    @Test func thePeriodOutlivesTheApp() throws {
        var changes: [Int?] = []
        settings.onAudioDaysChange = { changes.append($0) }
        settings.audioDays = 14
        let defaults = try #require(UserDefaults(suiteName: library.folder.path))
        #expect(AppSettings(defaults: defaults).audioDays == 14)
        settings.audioDays = nil
        #expect(AppSettings(defaults: defaults).audioDays == nil)
        #expect(changes == [14, nil])
        defaults.set(1, forKey: "audioDays")
        #expect(AppSettings(defaults: defaults).audioDays == nil, "never less than what can be chosen")
    }
}
