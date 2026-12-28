import Foundation
import Testing

@testable import ShowMyMeet

struct SpeakerLabelsTests {
    /// One word a second, one speaker for each.
    private func label(_ voices: [[Float]], known: [KnownVoice] = []) throws -> SpeakerLabels {
        let words = voices.indices.map {
            RecognizedWord(text: "w\($0)", start: Double($0), end: Double($0) + 0.9)
        }
        let line = TranscriptLine(track: .app, phrase: try #require(TranscriptPhrase(words)))
        let turns = words.map {
            TranscriptLine(track: .app, phrase: TranscriptPhrase(start: $0.start, end: $0.end, text: ""))
        }
        return SpeakerLabels([line], heard: .turns(voices, at: turns), known: known)
    }

    private let one: [Float] = [1, 0]
    private let two: [Float] = [0, 1]

    private func voice(_ name: String, _ values: [Float]) throws -> KnownVoice {
        KnownVoice(id: UUID(), projectID: UUID(), name: name, print: try #require(VoicePrint(values)), meetings: 1)
    }

    @Test func aPhraseIsDividedWhereTheSpeakerChanges() throws {
        let labels = try label([one, one, one, two, two])
        #expect(labels.speakers.map(\.number) == [1, 2])
        #expect(labels.lines.map(\.phrase.text) == ["w0 w1 w2", "w3 w4"])
        #expect(labels.lines.map(\.phrase.start) == [0, 3])
        #expect(labels.lines.map(\.author) == labels.speakers.map { .speaker($0.id) })
        #expect(abs(labels.speakers[0].seconds - 2.9) < 0.001)
    }

    @Test func aMomentOfAnotherVoiceDoesNotDivideAPhrase() throws {
        let labels = try label([one, one, two, one, one])
        #expect(labels.lines.map(\.phrase.text) == ["w0 w1 w2 w3 w4"])
        #expect(labels.speakers.count == 1)
        #expect(try label([two, one, one, one]).lines.count == 1)
    }

    @Test func aPhraseWithoutWordsGoesToWhoSpokeMost() {
        let line = TranscriptLine(track: .app, phrase: TranscriptPhrase(start: 0, end: 4, text: "old phrase"))
        let turns = [(0.0, 1.0), (1, 4)].map {
            TranscriptLine(track: .app, phrase: TranscriptPhrase(start: $0, end: $1, text: ""))
        }
        let labels = SpeakerLabels([line], heard: .turns([one, two], at: turns), known: [])
        #expect(labels.lines.map(\.id) == [line.id])
        #expect(labels.speakers.compactMap(\.print) == [VoicePrint(two)].compactMap(\.self))
    }

    @Test func whereNobodyIsHeardTheSpeakerStaysUnknown() {
        let line = TranscriptLine(track: .app, phrase: TranscriptPhrase(start: 0, end: 4, text: "a b"))
        let labels = SpeakerLabels([line], heard: .empty, known: [])
        #expect(labels.lines == [line])
        #expect(labels.speakers.isEmpty)
    }

    @Test func aKnownVoiceGetsItsName() throws {
        let labels = try label([one, one, two, two], known: [try voice("Олег", [0.1, 1])])
        #expect(labels.speakers.map(\.name) == ["", "Олег"])
        #expect(labels.speakers.map(\.isRecognized) == [false, true])
    }

    @Test func oneVoiceNamesOneSpeakerAndOnlyWhenItIsCertain() throws {
        let oleg = try voice("Олег", [1, 0])
        let prints = [[Float(0.95), 0.3], [1, 0.05], [0.8, 0.6]].compactMap { VoicePrint($0) }
        #expect(KnownVoice.recognize(Diarization(votes: [], prints: prints), among: [oleg]) == [1: oleg])
        #expect(KnownVoice.recognize(Diarization(votes: [], prints: [prints[2]]), among: [oleg]).isEmpty)
    }

    /// Two remarks of a voice with these traits.
    private func evidence(_ traits: [Int: Float]) -> VoiceEvidence? {
        VoiceEvidence([FakeVoices.traits(traits), FakeVoices.traits(traits)])
    }

    private func heard(_ print: [Float], _ evidence: VoiceEvidence?) throws -> Diarization {
        Diarization(votes: [], prints: [try #require(VoicePrint(print))], evidence: [evidence])
    }

    @Test func theEvidenceDecidesAndNotThePrint() throws {
        var oleg = try voice("Олег", [1, 0])
        oleg.evidence = evidence([1: 1])
        // As one person in two real calls: the prints are only 0.63 alike.
        let same = try heard([0.63, 0.777], evidence([1: 0.95, 2: 0.31]))
        #expect(KnownVoice.recognize(same, among: [oleg]) == [0: oleg])
        let other = try heard([1, 0.1], evidence([2: 1]))
        #expect(KnownVoice.recognize(other, among: [oleg]).isEmpty)
        #expect(oleg.closeness(to: other.prints[0], other.evidence[0]) < KnownVoice.likely)
    }

    @Test func betweenTwoVoicesThatBothFitTheOwnerDecides() throws {
        var (oleg, ivan) = (try voice("Олег", [1, 0]), try voice("Иван", [1, 0.01]))
        oleg.evidence = evidence([1: 1])
        ivan.evidence = evidence([1: 1, 2: 0.05])
        let heard = try heard([1, 0], evidence([1: 1]))
        #expect(KnownVoice.recognize(heard, among: [oleg]) == [0: oleg])
        #expect(KnownVoice.recognize(heard, among: [oleg, ivan]).isEmpty)
        #expect(ivan.closeness(to: heard.prints[0], heard.evidence[0]) >= KnownVoice.likely)
    }
}
