import Foundation
import SwiftData
import Testing

@testable import ShowMyMeet

@MainActor
struct TranscriptionCenterTests {
    private let library: TemporaryLibrary
    private let files: RecordingFiles
    private var store: LibraryStore { library.store }

    init() throws {
        library = try TemporaryLibrary()
        files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
    }

    private func center(_ recognizer: FakeRecognizer? = FakeRecognizer()) -> TranscriptionCenter {
        TranscriptionCenter(recognizer: recognizer, store: store, files: files, wait: { await Task.yield() })
    }

    /// A finished meeting: the app speaks in seconds 0 and 2, the owner in second 1.
    private func recorded() async throws -> UUID {
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        try files.prepare(id)
        for (track, levels) in [(Track.app, [Float(0.1), 0, 0.3]), (.microphone, [0, 0.2, 0])] {
            let writer = try TrackFileWriter(at: files.file(track, of: id))
            for level in levels {
                try writer.write([Float](repeating: level, count: 16_000))
            }
            writer.close()
        }
        try await store.setStatus(.completed, of: id, endedAt: .start.addingTimeInterval(3))
        return id
    }

    private func finish(_ center: TranscriptionCenter, _ id: UUID) async {
        while center.running.contains(id) {
            await Task.yield()
        }
    }

    @Test func aMeetingIsTranscribedWhileItRunsAndSaved() async throws {
        let id = try await recorded()
        let center = center()
        center.recordingStarted(id)
        center.recordingEnded(id)
        await finish(center, id)
        let lines = try #require(center.lines[id])
        #expect(lines.map(\.track) == [.app, .microphone, .app])
        #expect(lines.map(\.phrase.text) == ["1.", "2.", "3."])
        #expect(try await library.reopened().phrases(of: id) == lines)
        #expect(try await store.untranscribedMeetings().isEmpty)
        #expect(center.drafts[id] == nil)
    }

    @Test func anUnfinishedTranscriptIsMadeAgainAtTheNextLaunch() async throws {
        let id = try await recorded()
        // The app quit after the first phrase.
        let old = TranscriptLine(id: UUID(), track: .app, phrase: TranscriptPhrase(start: 0, end: 1, text: "old"))
        try await store.addPhrases([old], to: id)
        let center = center()
        await center.finishOld()
        #expect(try await store.phrases(of: id).map(\.phrase.text) == ["1.", "2.", "3."])
        let again = self.center(FakeRecognizer(fails: true))
        await again.finishOld()
        #expect(again.failed.isEmpty, "a complete transcript is left alone")
    }

    @Test func aFailureIsShownAndTriedAgain() async throws {
        let id = try await recorded()
        let center = center(FakeRecognizer(fails: true))
        await center.finishOld()
        #expect(center.failed == [id])
        #expect(center.running.isEmpty)
        #expect(try await store.untranscribedMeetings() == [id])
    }

    @Test func withoutAModelNothingIsLost() async throws {
        let id = try await recorded()
        let center = center(nil)
        center.recordingStarted(id)
        await center.finishOld()
        #expect(!center.hasModel)
        #expect(center.running.isEmpty)
        #expect(try await store.untranscribedMeetings() == [id])
    }

    @Test func aDeletedMeetingLeavesNoPhrases() async throws {
        let id = try await recorded()
        let center = center()
        center.recordingStarted(id)
        center.forget(id)
        try await store.deleteMeeting(id)
        #expect(center.lines[id] == nil)
        #expect(center.running.isEmpty)
        #expect(try await store.phrases(of: id).isEmpty)
        let left = try await store.write { @Sendable context in try context.fetch(FetchDescriptor<PhraseRecord>()).count
        }
        #expect(left == 0)
    }

    @Test func savedLinesAreReadWhenAMeetingIsOpened() async throws {
        let id = try await recorded()
        await center().finishOld()
        let later = center()
        #expect(later.lines[id] == nil)
        await later.load(id)
        #expect(later.lines[id]?.count == 3)
    }
}
