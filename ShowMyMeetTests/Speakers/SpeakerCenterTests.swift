import Foundation
import Testing

@testable import ShowMyMeet

@MainActor
struct SpeakerCenterTests {
    private let library: TemporaryLibrary
    private let files: RecordingFiles
    private var store: LibraryStore { library.store }

    init() throws {
        library = try TemporaryLibrary()
        files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
    }

    private func centers(_ model: FakeVoices? = FakeVoices()) -> (TranscriptionCenter, SpeakerCenter) {
        let transcripts = TranscriptionCenter(
            recognizer: FakeRecognizer(), store: store, files: files, wait: { await Task.yield() })
        let speakers = SpeakerCenter(
            model: model, store: store, files: files, transcripts: transcripts, wait: { await Task.yield() })
        return (transcripts, speakers)
    }

    /// Levels of the app's track, second by second. The owner says something in the first.
    private func record(_ levels: [Int]) async throws -> UUID {
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        try files.prepare(id)
        for (track, levels) in [(Track.app, levels), (.microphone, [5])] {
            let writer = try TrackFileWriter(at: files.file(track, of: id))
            for level in levels {
                try writer.write([Float](repeating: Float(level) / 10, count: 16_000))
            }
            writer.close()
        }
        try await store.setStatus(.completed, of: id, endedAt: .start)
        return id
    }

    private func names(_ speakers: SpeakerCenter, _ transcripts: TranscriptionCenter, _ id: UUID) -> [String] {
        (transcripts.lines[id] ?? []).filter { $0.track == .app }.map { speakers.name(of: $0, in: id) ?? "-" }
    }

    private let talk = [1, 1, 1, 1, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2]

    @Test func speakersAreToldApartDuringAndAfterTheMeeting() async throws {
        let id = try await record(talk)
        let (transcripts, speakers) = centers()
        transcripts.recordingStarted(id)
        // While it runs: preliminary names, nothing saved.
        while names(speakers, transcripts, id).filter({ $0 != "-" }).count < 8 {
            await Task.yield()
        }
        #expect(names(speakers, transcripts, id).prefix(8) == [1, 1, 1, 1, 2, 2, 2, 2].map { "Speaker \($0)" }[...])
        #expect(speakers.speakers[id] == nil)
        #expect(try await store.speakers(of: id).isEmpty)

        transcripts.recordingEnded(id)
        while speakers.speakers[id] == nil || speakers.running.contains(id) {
            await Task.yield()
        }
        #expect(names(speakers, transcripts, id) == talk.map { "Speaker \($0)" })
        #expect(transcripts.lines[id]?.count { $0.author == .me } == 1)
        #expect(try await store.meetingsWithoutSpeakers().isEmpty)
    }

    @Test func aNameGivenWhileTheMeetingRunsStays() async throws {
        let id = try await record(talk)
        let project = try await store.meetings().first?.projectID
        let (transcripts, speakers) = centers()
        transcripts.recordingStarted(id)
        while names(speakers, transcripts, id).filter({ $0 != "-" }).count < 8 {
            await Task.yield()
        }
        let lines = try #require(transcripts.lines[id]).filter { $0.track == .app }
        #expect(speakers.canNameLive(lines[4], in: id))
        await speakers.nameLive(" Олег ", lines[4], in: id)
        #expect(
            names(speakers, transcripts, id).prefix(5) == ["Speaker 1", "Speaker 1", "Speaker 1", "Speaker 1", "Олег"])
        #expect(try await store.givenNames(of: id).map(\.name) == ["Олег"])
        #expect(speakers.liveCandidates(for: lines[0], in: id, project: project).map(\.name) == ["Олег"])
        #expect(speakers.liveCandidates(for: lines[4], in: id, project: project).isEmpty)
        #expect(speakers.voices.isEmpty, "the voice is learned when all of it was heard")

        transcripts.recordingEnded(id)
        while speakers.speakers[id] == nil || speakers.running.contains(id) {
            await Task.yield()
        }
        #expect(names(speakers, transcripts, id) == talk.map { $0 == 2 ? "Олег" : "Speaker 1" })
        #expect(!speakers.canNameLive(lines[4], in: id))
        #expect(speakers.voices.map(\.name) == ["Олег"])
        #expect(try await store.givenNames(of: id).isEmpty)
    }

    /// The app quit during the meeting; the next launch finishes it.
    @Test func aNameGivenWhileTheMeetingRanOutlivesTheApp() async throws {
        let id = try await record(talk)
        try await store.setGivenNames([GivenName(name: "Олег", clicked: [4...5])], of: id)
        let (transcripts, speakers) = centers()
        await transcripts.finishOld()
        #expect(names(speakers, transcripts, id) == talk.map { $0 == 2 ? "Олег" : "Speaker 1" })
        #expect(speakers.voices.map(\.name) == ["Олег"])
    }

    /// Two people of one name: the second voice must not spoil what the project knows of the first.
    @Test func aNameGivenLiveToQuiteAnotherVoiceDoesNotTeachIt() async throws {
        let first = try await record(talk)
        let (transcripts, speakers) = centers()
        await transcripts.finishOld()
        await speakers.name(try #require(speakers.speakers[first]?.last), "Олег", remembersVoice: true, in: first)
        let before = try #require(speakers.voices.first)
        let next = try await record([3, 3, 3, 3])
        try await store.setGivenNames([GivenName(name: "Олег", clicked: [0...1])], of: next)
        await transcripts.finishOld()
        #expect(names(speakers, transcripts, next) == [String](repeating: "Олег", count: 4))
        #expect(speakers.voices.first?.evidence == before.evidence)
        #expect(speakers.voices.count == 1)
    }

    @Test func aNamedVoiceIsRecognizedInTheNextMeeting() async throws {
        let first = try await record(talk)
        let (transcripts, speakers) = centers()
        await transcripts.finishOld()
        let second = try #require(speakers.speakers[first]?.last)
        await speakers.name(second, "Олег", remembersVoice: true, in: first)
        #expect(names(speakers, transcripts, first)[4] == "Олег")
        #expect(speakers.voices.map(\.name) == ["Олег"])

        let next = try await record([2, 2, 2, 2, 3, 3, 3, 3])
        await transcripts.finishOld()
        #expect(
            names(speakers, transcripts, next) == [String](repeating: "Олег", count: 4)
                + [String](repeating: "Speaker 2", count: 4))
        let voice = try #require(speakers.voices.first)
        #expect(voice.meetings == 2)
        await speakers.delete(voice)
        #expect(speakers.voices.isEmpty)
        #expect(speakers.speakers[next]?.first?.print == nil)
        #expect(names(speakers, transcripts, next).first == "Олег")
    }

    @Test func thePeopleOfTheProjectAreOfferedTheMostLikelyFirst() async throws {
        let first = try await record(talk)
        let (transcripts, speakers) = centers()
        await transcripts.finishOld()
        let named = try #require(speakers.speakers[first])
        await speakers.name(named[0], "Ирина", remembersVoice: false, in: first)
        await speakers.name(named[1], "Олег", remembersVoice: true, in: first)
        let project = try #require(try await store.meetings().first?.projectID)
        #expect(speakers.people[project]?.map(\.name) == ["Ирина", "Олег"])

        // Voice 3 is new. Voice 2 is known, but the owner takes the name away to see what is offered.
        let next = try await record([3, 3, 3, 3, 2, 2, 2, 2])
        await transcripts.finishOld()
        let (stranger, oleg) = (
            try #require(speakers.speakers[next]?.first), try #require(speakers.speakers[next]?.last)
        )
        #expect(oleg.name == "Олег")
        #expect(oleg.isRecognized)
        let offered = speakers.candidates(for: stranger, in: next, project: project)
        #expect(offered.map(\.name) == ["Ирина", "Олег"] || offered.map(\.name) == ["Олег", "Ирина"])
        #expect(offered.allSatisfy { !$0.soundsAlike })
        #expect(offered.first { $0.name == "Олег" }?.meetings == 2)
        #expect(speakers.suggestion(for: stranger, in: next, project: project) == nil)
        var unnamed = oleg
        unnamed.name = ""
        #expect(speakers.suggestion(for: unnamed, in: next, project: project) == "Олег")
        let first3 = speakers.candidates(for: unnamed, in: next, project: project)
        #expect(first3.first == Candidate(name: "Олег", soundsAlike: true, meetings: 2))
        #expect(speakers.candidates(for: oleg, in: next, project: project).map(\.name) == ["Ирина"])
        #expect(speakers.candidates(for: stranger, in: next, project: UUID()).isEmpty, "other projects do not mix in")
    }

    @Test func aNameGivenByMistakeGoesWithTheVoiceItTaught() async throws {
        let first = try await record(talk)
        let (transcripts, speakers) = centers()
        await transcripts.finishOld()
        let project = try await store.meetings().first?.projectID
        let two = try #require(speakers.speakers[first]?.last)
        #expect(!speakers.soundsUnlike("Олег", two, project: project), "nobody has this name yet")
        await speakers.name(two, "Олег", remembersVoice: true, in: first)
        let right = try #require(speakers.voices.first)

        let next = try await record([3, 3, 3, 3])
        await transcripts.finishOld()
        let stranger = try #require(speakers.speakers[next]?.first)
        #expect(speakers.soundsUnlike(" олег".trimmingCharacters(in: .whitespaces), stranger, project: project))
        #expect(!speakers.soundsUnlike("Иван", stranger, project: project))
        // The owner clicked the wrong name all the same.
        await speakers.name(stranger, "Олег", remembersVoice: true, in: next)
        #expect(speakers.voices.map(\.meetings) == [2])
        let named = try #require(speakers.speakers[next]?.first)
        #expect(!speakers.soundsUnlike("Олег", named, project: project), "it is part of the voice now")
        await speakers.removeName(of: named, in: next)
        #expect(speakers.speakers[next]?.map(\.name) == [""])
        #expect(speakers.speakers[next]?.first?.print != nil, "the speaker can still be named")
        let left = try #require(speakers.voices.first)
        #expect(left.meetings == 1)
        #expect(left.evidence == right.evidence)
        #expect(left.print.similarity(to: right.print) > 0.9999)

        // The last name of a voice takes the voice with it.
        await speakers.removeName(of: try #require(speakers.speakers[first]?.last), in: first)
        #expect(speakers.voices.isEmpty)
        #expect(speakers.people.isEmpty)
    }

    @Test func meetingsOfEarlierBuildsAndFailuresAreTriedAgain() async throws {
        let id = try await record(talk)
        let (transcripts, failing) = centers(FakeVoices(failures: 1))
        await transcripts.finishOld()
        #expect(failing.failed == [id])
        #expect(try await store.meetingsWithoutSpeakers() == [id])
        await failing.finishOld()
        #expect(failing.failed.isEmpty)
        #expect(failing.speakers[id]?.count == 2)
    }

    @Test func withoutSoundOrModelsNothingIsLost() async throws {
        let id = try await record(talk)
        let (transcripts, without) = centers(nil)
        await transcripts.finishOld()
        await without.finishOld()
        #expect(names(without, transcripts, id).allSatisfy { $0 == "-" })
        try files.deleteAudio(of: id)
        let (_, speakers) = centers()
        await speakers.finishOld()
        #expect(try await store.phrases(of: id).count == talk.count + 1)
        #expect(try await store.meetingsWithoutSpeakers().isEmpty)
        #expect(speakers.failed.isEmpty)
    }

    @Test func aDeletedMeetingIsForgotten() async throws {
        let id = try await record(talk)
        let (transcripts, speakers) = centers()
        transcripts.recordingStarted(id)
        transcripts.forget(id)
        try await store.deleteMeeting(id)
        for _ in 0..<100 {
            await Task.yield()
        }
        #expect(speakers.speakers[id] == nil)
        #expect(speakers.running.isEmpty)
        #expect(speakers.failed.isEmpty)
    }

    @Test func aSampleIsTheLongestLineWithSound() async throws {
        let lines = [(0.0, 2.0), (5, 30), (40, 41)].map {
            TranscriptLine(track: .app, phrase: TranscriptPhrase(start: $0, end: $1, text: ""))
        }
        let sample = try #require(VoiceSample(meeting: UUID(), lines: lines))
        #expect(sample.start == 5)
        #expect(sample.end == 13)
        #expect(!VoicePlayer(files: files).canPlay(sample))
        #expect(VoicePlayer.loudness([0.01, -0.005]) == 50)
        #expect(VoicePlayer.loudness([0, 0]) == 1)
    }
}
