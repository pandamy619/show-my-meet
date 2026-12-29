import Foundation
import Testing

@testable import ShowMyMeet

/// Names given while a meeting runs, when the voices are grouped and numbered anew at every look.
struct GivenNameTests {
    private let one: [Float] = [1, 0, 0]
    private let two: [Float] = [0, 1, 0]
    private let three: [Float] = [0, 0, 1]

    /// Lines of four seconds, five seconds apart.
    private func lines(_ count: Int) -> [TranscriptLine] {
        (0..<count).map { index in
            TranscriptLine(
                track: .app,
                phrase: TranscriptPhrase(start: Double(index) * 5, end: Double(index) * 5 + 4, text: "\(index)"))
        }
    }

    private func names(_ live: LiveSpeakers, _ lines: [TranscriptLine]) -> [String] {
        lines.map { live.name(of: $0) ?? "-" }
    }

    @Test func aNameStaysWithItsVoiceWhenTheNumbersChange() {
        let lines = lines(6)
        var live = LiveSpeakers()
        live.update(.turns([one, two], at: Array(lines.prefix(2))), recognized: [:], lines: Array(lines.prefix(2)))
        live.give("Олег", to: lines[1])
        #expect(names(live, Array(lines.prefix(2))) == ["Speaker 1", "Олег"])

        var heard = Diarization.turns([one, two, three, two, one, two], at: lines)
        live.update(heard, recognized: [:], lines: lines)
        #expect(names(live, lines) == ["Speaker 1", "Олег", "Speaker 3", "Олег", "Speaker 1", "Олег"])
        heard.votes.swapAt(1, 2)
        heard.prints.swapAt(1, 2)
        live.update(heard, recognized: [:], lines: lines)
        #expect(names(live, lines) == ["Speaker 1", "Олег", "Speaker 2", "Олег", "Speaker 1", "Олег"])
    }

    @Test func aNameGivenForOneShortRemarkFindsTheRestOfTheVoice() {
        let lines = lines(5)
        var live = LiveSpeakers()
        live.update(.turns([one, one, one, two], at: lines), recognized: [:], lines: lines)
        live.give("Ирина", to: lines[0])
        live.update(.turns([one, one, one, two], at: lines), recognized: [:], lines: lines)
        // The remark is now taken for someone else's, but the owner knows better.
        live.update(.turns([two, one, one, two, one], at: lines), recognized: [:], lines: lines)
        let shown = names(live, lines)
        #expect(shown[0] == "Ирина")
        #expect([shown[1], shown[2], shown[4]] == ["Ирина", "Ирина", "Ирина"])
    }

    /// The app takes two people for one at first. Each keeps the name when it tells them apart.
    @Test func twoPeopleTakenForOneAreNamedLineByLine() {
        let lines = lines(6)
        var live = LiveSpeakers()
        live.update(.turns([one, one, one, one], at: lines), recognized: [:], lines: Array(lines.prefix(4)))
        live.give("Саша", to: lines[0])
        #expect(live.givenName(of: lines[1]) == "Саша")
        live.give("Серёга", to: lines[1], onlyLine: true)
        #expect(names(live, Array(lines.prefix(4))) == ["Саша", "Серёга", "Саша", "Саша"])

        live.update(.turns([one, two, one, two, two, one], at: lines), recognized: [:], lines: lines)
        #expect(names(live, lines) == ["Саша", "Серёга", "Саша", "Серёга", "Серёга", "Саша"])
        live.removeName(of: lines[1])
        #expect(names(live, lines) == ["Саша", "Speaker 2", "Саша", "Speaker 2", "Speaker 2", "Саша"])
    }

    @Test func aNameTakenFromOneLineLeavesTheVoiceItsName() {
        let lines = lines(3)
        var live = LiveSpeakers()
        live.update(.turns([one, one, one], at: lines), recognized: [:], lines: lines)
        live.give("Саша", to: lines[0])
        live.give("Серёга", to: lines[1], onlyLine: true)
        live.removeName(of: lines[1])
        #expect(names(live, lines) == ["Саша", "Саша", "Саша"])
    }

    @Test func aNameCanComeBeforeTheVoiceIsKnownAndBeChangedAndTakenAway() {
        let lines = lines(2)
        var live = LiveSpeakers()
        live.give("Олег", to: lines[0])
        #expect(names(live, lines) == ["Олег", "-"])
        live.update(.turns([one, one], at: lines), recognized: [0: "Пётр"], lines: lines)
        #expect(names(live, lines) == ["Олег", "Олег"], "the owner knows better than the voice")
        live.give("Иван", to: lines[1])
        #expect(names(live, lines) == ["Иван", "Иван"])
        #expect(live.given.map(\.name) == ["Иван"])
        live.removeName(of: lines[1])
        #expect(names(live, lines) == ["Speaker 1", "Speaker 1"], "a wrong name of the app goes too")
        #expect(live.givenName(of: lines[0]) == nil)
    }

    @Test func theFinalSpeakersGetTheNames() throws {
        let lines = lines(5)
        // The owner named two voices alike: a stray remark and the rest of one person.
        let given = [
            GivenName(name: "Ирина", clicked: [5...9]), GivenName(name: "Олег", clicked: [0...4, 10...14]),
        ]
        let known = KnownVoice(
            id: UUID(), projectID: UUID(), name: "Пётр", print: try #require(VoicePrint(two)), meetings: 1)
        var labels = SpeakerLabels(lines, heard: .turns([one, two, three, two, three], at: lines), known: [known])
        #expect(labels.speakers.map(\.name) == ["", "Пётр", ""])
        let named = labels.apply(given)
        #expect(labels.speakers.map(\.name) == ["Олег", "Ирина"])
        #expect(labels.speakers.map(\.number) == [1, 2])
        #expect(labels.speakers.allSatisfy { !$0.isRecognized && $0.voiceID == nil })
        #expect(named == Set(labels.speakers.map(\.id)))
        #expect(labels.speakers.map(\.seconds) == [12, 8])
        #expect(labels.lines.map(\.author) == [0, 1, 0, 1, 0].map { .speaker(labels.speakers[$0].id) })
    }

    /// Two people stayed one voice to the end: the clicked line is still the other's.
    @Test func aClickedLineKeepsItsNameInTheEnd() {
        let lines = lines(3)
        var labels = SpeakerLabels(lines, heard: .turns([one, one, one], at: lines), known: [])
        let named = labels.apply([
            GivenName(name: "Саша", clicked: [0...4]),
            GivenName(name: "Серёга", clicked: [5...9], yieldsTo: ["Саша"]),
        ])
        #expect(labels.speakers.map(\.name) == ["Саша", "Серёга"])
        #expect(labels.lines.map(\.author) == [0, 1, 0].map { .speaker(labels.speakers[$0].id) })
        #expect(named == [labels.speakers[0].id], "nothing is known of the other's voice")
        #expect(labels.speakers[1].print == nil)
    }

    @Test func withoutNamesNothingChanges() {
        let lines = lines(3)
        var labels = SpeakerLabels(lines, heard: .turns([one, two, one], at: lines), known: [])
        let before = labels
        #expect(labels.apply([]).isEmpty)
        #expect(labels == before)
    }
}
