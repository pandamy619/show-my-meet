import Foundation
import Testing

@testable import ShowMyMeet

@MainActor
struct TranscriptRenewalTests {
    private let library: TemporaryLibrary
    private let files: RecordingFiles
    private var store: LibraryStore { library.store }

    init() throws {
        library = try TemporaryLibrary()
        files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
    }

    private func centers(_ recognizer: FakeRecognizer) -> (TranscriptionCenter, SpeakerCenter) {
        let transcripts = TranscriptionCenter(
            recognizer: recognizer, store: store, files: files, wait: { await Task.yield() })
        let speakers = SpeakerCenter(
            model: FakeVoices(), store: store, files: files, transcripts: transcripts, wait: { await Task.yield() })
        return (transcripts, speakers)
    }

    /// Keeps the speaker center, which transcripts only refer to, until the work is done.
    private func run(_ recognizer: FakeRecognizer, _ work: (TranscriptionCenter) async -> Void) async {
        let (transcripts, speakers) = centers(recognizer)
        await work(transcripts)
        withExtendedLifetime(speakers) {}
    }

    /// A meeting the model "old" transcribed: four seconds of voice 1, four of voice 2; the owner in the first.
    private func recorded() async throws -> UUID {
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        try files.prepare(id)
        for (track, levels) in [(Track.app, [1, 1, 1, 1, 2, 2, 2, 2]), (.microphone, [5])] {
            let writer = try TrackFileWriter(at: files.file(track, of: id))
            for level in levels {
                try writer.write([Float](repeating: Float(level) / 10, count: 16_000))
            }
            writer.close()
        }
        try await store.setStatus(.completed, of: id, endedAt: .start)
        await run(FakeRecognizer(name: "old")) { await $0.finishOld() }
        return id
    }

    private func texts(_ id: UUID) async throws -> [String] {
        try await store.phrases(of: id).map(\.phrase.text)
    }

    @Test func anEarlierModelsTranscriptIsReplacedAndNamesStay() async throws {
        let id = try await recorded()
        let second = try #require(try await store.speakers(of: id).last)
        try await store.nameSpeaker(second.id, "Олег", remembersVoice: true)
        #expect(try await store.meetingsTranscribed(without: "old").isEmpty)

        let recognizer = FakeRecognizer(mark: "!", name: "new")
        let (transcripts, speakers) = centers(recognizer)
        await transcripts.load(id)
        await speakers.load(id)
        await transcripts.renewOld()
        #expect(transcripts.renewing.isEmpty)
        #expect(try await texts(id) == ["1!", "5!", "1!", "1!", "1!", "2!", "2!", "2!", "2!"])
        // On screen as in the library.
        #expect(transcripts.lines[id]?.map(\.phrase.text) == (try await texts(id)))
        #expect(speakers.speakers[id]?.map(\.name) == ["", "Олег"])
        #expect(try await store.speakers(of: id).map(\.number) == [1, 2])
        let voice = try #require(try await store.voices().first)
        #expect(voice.meetings == 1)
        #expect(voice.print.similarity(to: FakeVoices.voice(2)) > 0.999)
        #expect(try await store.meetingsWithoutSpeakers().isEmpty)

        let sessions = recognizer.sessions.withLock { $0 }
        await transcripts.renewOld()
        #expect(recognizer.sessions.withLock { $0 } == sessions, "once is enough")
    }

    @Test func aFailureLeavesTheOldTranscript() async throws {
        let id = try await recorded()
        let before = try await store.phrases(of: id)
        await run(FakeRecognizer(fails: true, name: "new")) { transcripts in
            await transcripts.renewOld()
            #expect(transcripts.renewing.isEmpty)
        }
        #expect(try await store.phrases(of: id) == before)
        #expect(try await store.meetingsTranscribed(without: "new") == [id], "the next launch tries again")
    }

    @Test func withoutAllItsSoundAMeetingIsLeftAlone() async throws {
        let id = try await recorded()
        let before = try await store.phrases(of: id)
        try FileManager.default.removeItem(at: files.file(.microphone, of: id))
        await run(FakeRecognizer(mark: "!", name: "new")) { await $0.renewOld() }
        #expect(try await store.phrases(of: id) == before)
    }

    @Test func nothingHeardDoesNotReplaceText() async throws {
        let id = try await recorded()
        let before = try await store.phrases(of: id)
        let nothing = RenewedTranscript(own: [], others: SpeakerLabels([], heard: .empty, known: []), hasSpeakers: true)
        try await store.renewTranscript(of: id, with: nothing, model: "new")
        #expect(try await store.phrases(of: id) == before)
        #expect(try await store.meetingsTranscribed(without: "new").isEmpty)
    }

    // MARK: Corrections

    private func line(_ start: Double, _ end: Double, _ author: Author = .others) -> TranscriptLine {
        TranscriptLine(track: .app, phrase: TranscriptPhrase(start: start, end: end, text: "text"), author: author)
    }

    private func speaker(_ name: String, print: VoicePrint? = FakeVoices.voice(1)) -> Speaker {
        Speaker(id: UUID(), number: 1, name: name, print: print, seconds: 5)
    }

    @Test func linesGivenByHandStayWithTheirAuthors() {
        let (oleg, guest) = (speaker("Олег"), speaker("Гость", print: nil))
        var labels = SpeakerLabels([], heard: .empty, known: [])
        let new = speaker("")
        labels.speakers = [new]
        labels.lines = [(0.2, 9), (10, 12), (13, 15)].map { line($0.0, $0.1, .speaker(new.id)) }
        var corrections = OwnerCorrections(
            lines: [line(0, 9, .speaker(oleg.id)), line(10, 12, .me), line(13.1, 15, .speaker(guest.id))],
            speakers: [oleg, guest])
        corrections.apply(to: &labels)
        #expect(labels.speakers.map(\.name) == ["Олег", "Гость"])
        #expect(labels.speakers.map(\.number) == [1, 2])
        #expect(labels.lines.map(\.author) == [.speaker(new.id), .me, .speaker(labels.speakers[1].id)])
        #expect(corrections.successors == [new.id: oleg.id])
    }

    @Test func speakersTheOwnerJoinedStayOne() {
        let oleg = speaker("Олег")
        var labels = SpeakerLabels([], heard: .empty, known: [])
        labels.speakers = [speaker(""), speaker("")]
        labels.lines = labels.speakers.enumerated().map { index, new in
            line(Double(index) * 5, Double(index) * 5 + 4, .speaker(new.id))
        }
        var corrections = OwnerCorrections(lines: [line(0, 10, .speaker(oleg.id))], speakers: [oleg])
        corrections.apply(to: &labels)
        #expect(labels.speakers.map(\.name) == ["Олег"])
        #expect(labels.speakers.first?.seconds == 10)
        #expect(Set(labels.lines.map(\.author)).count == 1)
    }

    @Test func aNameTheAppGaveIsNotTakenForTheOwners() {
        var old = speaker("Олег")
        old.isRecognized = true
        var labels = SpeakerLabels([], heard: .empty, known: [])
        labels.speakers = [speaker("")]
        labels.lines = [line(0, 4, .speaker(labels.speakers[0].id))]
        var corrections = OwnerCorrections(lines: [line(0, 4, .speaker(old.id))], speakers: [old])
        corrections.apply(to: &labels)
        #expect(labels.speakers.map(\.name) == [""])
    }
}
