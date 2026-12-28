import Foundation
import Testing

@testable import ShowMyMeet

struct VoiceEvidenceTests {
    private func evidence(_ traits: [Int: Float], remarks: Int) throws -> VoiceEvidence {
        try #require(VoiceEvidence([VoiceTraits](repeating: FakeVoices.traits(traits), count: remarks)))
    }

    @Test func aLongMeetingDoesNotSpeakAgainstOnePerson() throws {
        // A voice that sounds a little different the next day.
        let (one, other) = ([1: Float(1)], [1: Float(0.95), 2: 0.31])
        let short = try #require(
            try evidence(one, remarks: 10).likelihoodOfOnePerson(inAnotherMeeting: evidence(other, remarks: 10)))
        let long = try #require(
            try evidence(one, remarks: 900).likelihoodOfOnePerson(inAnotherMeeting: evidence(other, remarks: 900)))
        #expect(short > 50)
        #expect(long > 50)
        #expect(try evidence(one, remarks: 900).likelihoodOfOnePerson(with: evidence(other, remarks: 900)) < 0)
    }

    @Test func whatWasAddedCanBeTakenOutAgain() throws {
        let (one, other) = (try evidence([1: 1], remarks: 3), try evidence([2: 1], remarks: 2))
        #expect(one.adding(other).removing(other) == one)
        #expect(one.removing(one) == nil)
        #expect(VoiceEvidence.joined(nil, other) == other)
        #expect(VoiceEvidence.joined(one, nil) == one)
    }

    @Test func itSurvivesTheLibrary() throws {
        let evidence = try evidence([1: 0.5, 7: -2], remarks: 4)
        #expect(VoiceEvidence(data: evidence.data) == evidence)
        #expect(VoiceEvidence(data: Data()) == nil)
        #expect(VoiceEvidence(data: Data([1, 2, 3])) == nil)
        #expect(VoiceEvidence(data: Data(numbers: [Float.nan, 1, 1])) == nil)
        #expect(VoiceEvidence(data: Data(numbers: [Float(0), 1, 1])) == nil)
    }

    @Test func voicesOfDifferentModelsCannotBeCompared() throws {
        let other = try #require(VoiceEvidence([VoiceTraits(values: [1, 2], spread: [3, 3])]))
        #expect(try evidence([1: 1], remarks: 2).likelihoodOfOnePerson(inAnotherMeeting: other) == nil)
        #expect(try evidence([1: 1], remarks: 2).removing(other) == nil)
    }
}
