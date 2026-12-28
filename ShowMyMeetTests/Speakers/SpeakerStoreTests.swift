import Foundation
import Testing

@testable import ShowMyMeet

struct SpeakerStoreTests {
    private let library: TemporaryLibrary
    private var store: LibraryStore { library.store }

    init() throws {
        library = try TemporaryLibrary()
    }

    /// A meeting in which each voice says a line of four seconds.
    private func meeting(_ voices: [[Float]], in project: UUID? = nil) async throws -> UUID {
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: project, now: .start)
        try await store.setStatus(.completed, of: id)
        let lines = voices.indices.map { index in
            TranscriptLine(
                track: .app,
                phrase: TranscriptPhrase(start: Double(index) * 5, end: Double(index) * 5 + 4, text: "\(index)"))
        }
        let known = try await store.voices().filter { [project] in project == nil || $0.projectID == project }
        try await store.setSpeakers(SpeakerLabels(lines, heard: .turns(voices, at: lines), known: known), of: id)
        return id
    }

    private func names(_ meeting: UUID) async throws -> [String] {
        try await store.speakers(of: meeting).map(\.name)
    }

    private let one: [Float] = [1, 0, 0]
    private let two: [Float] = [0, 1, 0]

    @Test func aNameAppliesToTheMeetingAndTheVoiceToTheNextOne() async throws {
        let first = try await meeting([one, two, one])
        let speakers = try await store.speakers(of: first)
        #expect(speakers.map(\.number) == [1, 2])
        #expect(try await store.voices().isEmpty, "nothing is remembered without a name")
        try await store.nameSpeaker(speakers[0].id, " Ирина ", remembersVoice: true)
        try await store.nameSpeaker(speakers[1].id, "Олег", remembersVoice: false)
        #expect(try await store.voices().map(\.name) == ["Ирина"])

        let second = try await meeting([two, one])
        #expect(try await names(second) == ["", "Ирина"])
        #expect(try await store.speakers(of: second).map(\.isRecognized) == [false, true])
        #expect(try await library.reopened().voices().first?.meetings == 2)
        #expect(
            try await library.reopened().phrases(of: first).map(\.author)
                == [0, 1, 0].map { .speaker(speakers[$0].id) })
        await #expect(throws: LibraryError.emptyName) {
            try await store.nameSpeaker(speakers[0].id, " ", remembersVoice: true)
        }
    }

    @Test func theEvidenceOfAVoiceComesAndGoesWithItsSpeakers() async throws {
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        let line = TranscriptLine(track: .app, phrase: TranscriptPhrase(start: 0, end: 4, text: "text"))
        var heard = Diarization.turns([one], at: [line])
        let evidence = try #require(VoiceEvidence([FakeVoices.traits([1: 1])]))
        heard.evidence = [evidence]
        try await store.setSpeakers(SpeakerLabels([line], heard: heard, known: []), of: id)
        let speaker = try #require(try await library.reopened().speakers(of: id).first)
        #expect(speaker.evidence == evidence)
        try await store.nameSpeaker(speaker.id, "Олег", remembersVoice: true)
        #expect(try await library.reopened().voices().first?.evidence == evidence)
        #expect(try await store.people().values.first?.map(\.name) == ["Олег"])
        // Deleting the voice deletes all that was kept of it.
        try await store.deleteVoice(try #require(try await store.voices().first).id)
        #expect(try await store.speakers(of: id).first?.evidence == nil)
        #expect(try await store.people().values.first?.map(\.name) == ["Олег"], "the name stays")
    }

    @Test func aVoiceIsKnownOnlyInItsProject() async throws {
        let (work, home) = (
            try await store.createProject(name: "Work", now: .start),
            try await store.createProject(name: "Home", now: .start)
        )
        let first = try await meeting([one], in: work.id)
        try await store.nameSpeaker(try await store.speakers(of: first)[0].id, "Ирина", remembersVoice: true)
        #expect(try await names(meeting([one], in: home.id)) == [""])
        // A meeting that moves takes its voices along.
        try await store.moveMeeting(first, to: home.id)
        #expect(try await store.voices().map(\.projectID) == [home.id])
        #expect(try await names(meeting([one], in: home.id)) == ["Ирина"])
        try await store.deleteProject(home.id, now: .start)
        #expect(try await store.voices().isEmpty)
        #expect(try await names(first) == ["Ирина"])
        #expect(try await store.speakers(of: first)[0].print == nil)
    }

    @Test func aCorrectedNameLeavesNoWrongVoiceBehind() async throws {
        let first = try await meeting([one])
        let speaker = try await store.speakers(of: first)[0].id
        try await store.nameSpeaker(speaker, "Олег", remembersVoice: true)
        try await store.nameSpeaker(speaker, "Ирина", remembersVoice: true)
        #expect(try await store.voices().map(\.name) == ["Ирина"])
        // The same name again changes nothing.
        let before = try await store.voices()
        try await store.nameSpeaker(speaker, "Ирина", remembersVoice: true)
        #expect(try await store.voices() == before)
        // A wrongly recognized voice keeps its own print.
        let second = try await meeting([[0.95, 0.3, 0]])
        #expect(try await names(second) == ["Ирина"])
        try await store.nameSpeaker(try await store.speakers(of: second)[0].id, "Анна", remembersVoice: true)
        let voices = try await store.voices()
        #expect(voices.map(\.name) == ["Анна", "Ирина"])
        #expect(voices.last?.print == before.first?.print)
        try await store.nameSpeaker(speaker, "Ирина", remembersVoice: false)
        #expect(try await store.voices().map(\.name) == ["Анна"])
    }

    @Test func aVoiceIsMadeOfAllMeetingsItWasNamedIn() async throws {
        for values in [[Float(1), 0, 0], [0.8, 0.6, 0]] {
            let id = try await meeting([values])
            try await store.nameSpeaker(try await store.speakers(of: id)[0].id, "Ирина", remembersVoice: true)
        }
        let voice = try #require(try await store.voices().first)
        #expect(try await store.voices().count == 1)
        #expect(voice.meetings == 2)
        let middle = try #require(VoicePrint([0.9, 0.3, 0]))
        #expect(voice.print.similarity(to: middle) > 0.999)
    }

    @Test func mergingMovesLinesAndTeachesTheVoice() async throws {
        let id = try await meeting([one, two, one])
        let speakers = try await store.speakers(of: id)
        try await store.nameSpeaker(speakers[0].id, "Олег", remembersVoice: true)
        // Into the one without a name: the name stays all the same.
        try await store.mergeSpeaker(speakers[0].id, into: speakers[1].id)
        let left = try await store.speakers(of: id)
        #expect(left.map(\.name) == ["Олег"])
        #expect(left.first?.seconds == 12)
        #expect(try await Set(store.phrases(of: id).map(\.author)) == [.speaker(left[0].id)])
        let voice = try #require(try await store.voices().first)
        #expect(voice.print.similarity(to: try #require(VoicePrint([2, 1, 0]))) > 0.999)
        #expect(try await store.voices().count == 1)
    }

    @Test func oneLineCanBeGivenToSomeoneElse() async throws {
        let id = try await meeting([one, two, one])
        let speakers = try await store.speakers(of: id)
        let lines = try await store.phrases(of: id)
        try await store.setAuthor(.me, of: lines[0].id)
        try await store.setNewAuthor("Анна", of: lines[2].id)
        #expect(try await store.phrases(of: id).first?.author == .me)
        // The first speaker has no lines left.
        #expect(try await store.speakers(of: id).map(\.name) == ["", "Анна"])
        try await store.setAuthor(.speaker(speakers[1].id), of: lines[0].id)
        #expect(try await library.reopened().phrases(of: id).first?.author == .speaker(speakers[1].id))
        #expect(try await store.voices().isEmpty)
        await #expect(throws: LibraryError.speakerNotFound) {
            try await store.setAuthor(.speaker(speakers[0].id), of: lines[0].id)
        }
    }

    /// Files of the library that hold the print of a voice.
    private func bytesOnDisk(_ voice: [Float]) throws -> [String] {
        let print = try #require(VoicePrint(voice)).data
        return try FileManager.default.contentsOfDirectory(atPath: library.folder.path).filter { name in
            let path = library.folder.appending(path: name).path
            return FileManager.default.contents(atPath: path)?.range(of: print) != nil
        }
    }

    @Test func aDeletedVoiceIsGoneFromTheDisk() async throws {
        // Numbers that appear nowhere else.
        let odd = [Float(0.123_456), 0.654_321, 0.777_777]
        let first = try await meeting([odd, one])
        let speakers = try await store.speakers(of: first)
        try await store.nameSpeaker(speakers[0].id, "Олег", remembersVoice: true)
        let second = try await meeting([odd])
        let voice = try #require(try await store.voices().first)
        #expect(try !bytesOnDisk(odd).isEmpty)
        try await store.deleteVoice(voice.id)
        #expect(try await store.voices().isEmpty)
        #expect(try await names(second) == ["Олег"], "names in past meetings stay")
        let reopened = try library.reopened()
        #expect(try await reopened.speakers(of: first).map { $0.print == nil } == [true, false])
        #expect(try await reopened.speakers(of: second).map { $0.print == nil } == [true])
        #expect(try bytesOnDisk(odd) == [], "not even in the free pages or the log of the database")
        #expect(try await names(meeting([odd])) == [""])

        try await store.deleteVoices(of: try #require(try await store.projects().first).id)
        #expect(try await library.reopened().speakers(of: first).allSatisfy { $0.print == nil })
        #expect(try bytesOnDisk(one) == [])
    }

    @Test func deletingAMeetingKeepsTheVoice() async throws {
        let id = try await meeting([one])
        try await store.nameSpeaker(try await store.speakers(of: id)[0].id, "Олег", remembersVoice: true)
        try await store.deleteMeeting(id)
        #expect(try await store.voices().map(\.meetings) == [0])
        #expect(try await names(meeting([one])) == ["Олег"])
    }
}
