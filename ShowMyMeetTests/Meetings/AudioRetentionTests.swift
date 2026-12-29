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
    private func meeting(_ daysAgo: Double, isFinished: Bool = true, isOver: Bool = true) async throws -> UUID {
        let id = UUID()
        let end = Date.start.addingTimeInterval(-daysAgo * Self.day)
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: end.addingTimeInterval(-60))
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
