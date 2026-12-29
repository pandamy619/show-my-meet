import Foundation
import Testing

@testable import ShowMyMeet

/// Known voices across projects and names, and voices that do not belong to a meeting.
@MainActor
struct FamiliarVoiceTests {
    private let library: TemporaryLibrary
    private let files: RecordingFiles
    private let transcripts: TranscriptionCenter
    private let speakers: SpeakerCenter
    private var store: LibraryStore { library.store }

    init() throws {
        library = try TemporaryLibrary()
        files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
        transcripts = TranscriptionCenter(
            recognizer: FakeRecognizer(), store: library.store, files: files, wait: { await Task.yield() })
        speakers = SpeakerCenter(
            model: FakeVoices(), store: library.store, files: files, transcripts: transcripts,
            wait: { await Task.yield() })
    }

    /// Voices of the app's track, second by second. The meeting is over and its speakers are told apart.
    private func meeting(_ voices: [Int], in project: UUID? = nil, names: [GivenName] = []) async throws -> UUID {
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: project, now: .start)
        try files.prepare(id)
        for (track, levels) in [(Track.app, voices), (.microphone, [5])] {
            let writer = try TrackFileWriter(at: files.file(track, of: id))
            for level in levels {
                try writer.write([Float](repeating: Float(level) / 10, count: 16_000))
            }
            writer.close()
        }
        try await store.setStatus(.completed, of: id, endedAt: .start)
        try await store.setGivenNames(names, of: id)
        await transcripts.finishOld()
        return id
    }

    private func names(_ meeting: UUID) -> [String] { (speakers.speakers[meeting] ?? []).map(\.name) }

    /// A project that knows the voice 2 as Сергей.
    private func work() async throws -> (project: UUID, meeting: UUID) {
        let project = try await store.createProject(name: "Работа", now: .start).id
        let first = try await meeting([1, 1, 1, 1, 2, 2, 2, 2], in: project)
        let two = try #require(speakers.speakers[first]?.last)
        await speakers.name(two, "Сергей", remembersVoice: true, in: first)
        return (project, first)
    }

    @Test func aMeetingWithoutAProjectIsComparedWithAllVoices() async throws {
        let (project, _) = try await work()
        let inbox = try await meeting([2, 2, 2, 2, 3, 3, 3, 3])
        #expect(names(inbox) == ["Сергей", ""])
        #expect(speakers.speakers[inbox]?.first?.isRecognized == true)
        let stranger = try #require(speakers.speakers[inbox]?.last)
        #expect(speakers.candidates(for: stranger, in: inbox, project: speakers.inbox).map(\.name) == ["Сергей"])
        // It goes along to its project, which still knows one voice.
        try await store.moveMeeting(inbox, to: project)
        #expect(try await store.voices().map(\.name) == ["Сергей"])

        let other = try await store.createProject(name: "Личное", now: .start).id
        let apart = try await meeting([2, 2, 2, 2], in: other)
        #expect(names(apart) == [""], "projects do not mix")
    }

    @Test func aNameIsShownWhileTheProjectIsNotChosen() async throws {
        _ = try await work()
        let id = UUID()
        try await store.addDraft(id, app: .link, title: "Call", projectID: nil, now: .start)
        try files.prepare(id)
        for track in Track.allCases {
            let writer = try TrackFileWriter(at: files.file(track, of: id))
            for _ in 0..<14 {
                try writer.write([Float](repeating: track == .app ? 0.2 : 0, count: 16_000))
            }
            writer.close()
        }
        transcripts.recordingStarted(id)
        func shown() -> String? {
            transcripts.lines[id]?.first { $0.track == .app }.flatMap { speakers.name(of: $0, in: id) }
        }
        while shown() == nil {
            await Task.yield()
        }
        #expect(shown() == "Сергей")
        let line = try #require(transcripts.lines[id]?.first { $0.track == .app })
        let speaker = try #require(speakers.liveSpeaker(of: line, in: id))
        #expect(speakers.familiarVoice(of: speaker, named: "Серега", project: nil)?.name == "Сергей")
        transcripts.forget(id)
    }

    @Test func aKnownVoiceIsAskedAboutBeforeItGetsAnotherName() async throws {
        let (project, first) = try await work()
        let next = try await meeting([2, 2, 2, 2, 3, 3, 3, 3], in: project)
        let (known, stranger) = (
            try #require(speakers.speakers[next]?.first), try #require(speakers.speakers[next]?.last)
        )
        #expect(speakers.familiarVoice(of: known, named: "Серега", project: project)?.name == "Сергей")
        #expect(speakers.familiarVoice(of: known, named: "сергей", project: project) == nil)
        #expect(speakers.familiarVoice(of: stranger, named: "Иван", project: project) == nil)
        // The only meeting of a voice: a new name is a correction, not a second name.
        await speakers.name(stranger, "Иван", remembersVoice: true, in: next)
        let ivan = try #require(speakers.speakers[next]?.last)
        #expect(speakers.familiarVoice(of: ivan, named: "Пётр", project: project) == nil)

        let voice = try #require(speakers.voices.first { $0.name == "Сергей" })
        await speakers.rename(voice, to: " Серега ")
        await speakers.name(known, "Серега", remembersVoice: true, in: next)
        #expect(names(first) == ["", "Серега"])
        #expect(names(next) == ["Серега", "Иван"])
        #expect(speakers.voices.map(\.name) == ["Иван", "Серега"])
        #expect(speakers.voices.last?.meetings == 2)
    }

    @Test func twoNamesOfOneVoiceAreJoined() async throws {
        let (project, first) = try await work()
        let whole = try #require(speakers.voices.first)
        let next = try await meeting([2, 2, 2, 2, 3, 3, 3, 3], in: project)
        // As earlier builds let it happen.
        await speakers.name(try #require(speakers.speakers[next]?.first), "Серега", remembersVoice: true, in: next)
        #expect(speakers.voices.count == 2)
        let third = try await meeting([2, 2, 2, 2], in: project)
        #expect(names(third) == [""], "with two names for it the app shows none")

        let twins = try #require(speakers.twins(in: project).first)
        #expect(Set([twins.one.name, twins.other.name]) == ["Сергей", "Серега"])
        let wrong = twins.one.name == "Серега" ? twins.one : twins.other
        await speakers.rename(wrong, to: "Сергей")
        #expect(speakers.twins(in: project).isEmpty)
        let joined = try #require(speakers.voices.first)
        #expect(speakers.voices.count == 1)
        #expect(joined.meetings == 2)
        #expect(joined.print.similarity(to: whole.print) > 0.9999)
        #expect(names(first) == ["", "Сергей"])
        #expect(names(next).first == "Сергей")
        let fourth = try await meeting([2, 2, 2, 2], in: project)
        #expect(names(fourth) == ["Сергей"])
        // Taking one meeting out again leaves the voice of the other.
        await speakers.removeName(of: try #require(speakers.speakers[next]?.first), in: next)
        #expect(speakers.voices.first?.evidence == whole.evidence)
    }

    /// The owner named a voice early in the call, before the app knew whose it was.
    @Test func aSecondNameGivenLiveWaitsForTheOwner() async throws {
        let (project, _) = try await work()
        let named = try await meeting(
            [2, 2, 2, 2], in: project, names: [GivenName(name: "Серега", clicked: [0...1])])
        #expect(names(named) == ["Серега"], "the name stays")
        #expect(speakers.voices.map(\.name) == ["Сергей"], "but there is no second voice")
        let speaker = try #require(speakers.speakers[named]?.first)
        #expect(speaker.voiceID == nil)
        #expect(speakers.familiarVoice(of: speaker, named: speaker.name, project: project)?.name == "Сергей")

        _ = try await meeting(
            [2, 2, 2, 2], in: project, names: [GivenName(name: "Олег", clicked: [0...1], isSomeoneElse: true)])
        #expect(speakers.voices.map(\.name) == ["Олег", "Сергей"], "the owner was asked already")
    }

    @Test func namesFromEarlierBuildsAreRead() throws {
        let old = #"[{"nearby":[],"yieldsTo":[],"name":"Петя","clicked":[[14.82,16.54]]}]"#
        let names = try JSONDecoder().decode([GivenName].self, from: Data(old.utf8))
        #expect(names.map(\.name) == ["Петя"])
        #expect(names.first?.isSomeoneElse == nil)
    }

    @Test func aVoiceFromTheBackgroundIsDeletedWithItsLines() async throws {
        let (project, first) = try await work()
        let id = try await meeting([1, 1, 1, 1, 3, 3, 1, 1, 1, 1], in: project)
        let noise = try #require(speakers.speakers[id]?.last)
        let tasks = [MeetingTask(meetingID: id, title: "a", assignee: .speaker(noise.id, name: "Speaker 2"), start: 4)]
        try await store.saveSummary(MeetingSummary(model: "m", madeAt: .start), tasks: tasks, of: id)
        await speakers.name(noise, "Телевизор", remembersVoice: true, in: id)
        #expect(speakers.voices.count == 2)
        let before = transcripts.lines[id]?.count ?? 0

        await speakers.delete(noise, in: id)
        #expect(names(id).count == 1)
        #expect(transcripts.lines[id]?.count == before - 2)
        #expect(transcripts.lines[id]?.contains { $0.author == .others } == false)
        #expect(speakers.voices.map(\.name) == ["Сергей"], "the project forgets it as well")
        #expect(try await store.tasks().first?.assignee == .other("Телевизор"))
        #expect(names(first) == ["", "Сергей"])
        #expect(files.hasAudio(of: id))

        // A newer speech model hears it again, but it stays away.
        let heard = [1, 1, 1, 1, 3, 3, 1, 1, 1, 1].enumerated().map { second, voice in
            TranscriptLine(
                track: .app,
                phrase: TranscriptPhrase(start: Double(second), end: Double(second) + 1, text: "\(voice)"))
        }
        let voices = [1, 1, 1, 1, 3, 3, 1, 1, 1, 1].map { [Float($0 == 1 ? 1 : 0), Float($0 == 1 ? 0 : 1)] }
        let labels = SpeakerLabels(heard, heard: .turns(voices, at: heard), known: [])
        #expect(labels.speakers.count == 2)
        try await store.renewTranscript(
            of: id, with: RenewedTranscript(own: [], others: labels, hasSpeakers: true), model: "new")
        #expect(try await store.speakers(of: id).count == 1)
        #expect(try await store.phrases(of: id).map(\.phrase.text) == [String](repeating: "1", count: 8))
    }
}
