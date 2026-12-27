import Foundation
import Testing

@testable import ShowMyMeet

struct DiarizerTests {
    /// Levels of consecutive seconds.
    private func sound(_ seconds: [Int]) -> [Float] {
        seconds.flatMap { [Float](repeating: Float($0) / 10, count: 16_000) }
    }

    private func run(_ seconds: [Int], pieces: [Int] = []) async throws -> Diarization {
        let sound = sound(seconds)
        var diarizer = Diarizer(model: FakeVoices())
        for piece in pieces {
            try await diarizer.advance(isComplete: false) { from, count in
                Array(sound.prefix(piece * 16_000).dropFirst(from).prefix(count))
            }
        }
        try await diarizer.advance(isComplete: true) { from, count in Array(sound.dropFirst(from).prefix(count)) }
        return diarizer.result()
    }

    private let talk = [2, 2, 2, 2, 0, 1, 1, 1, 1, 1, 0, 0, 2, 2, 2, 2, 2, 1, 1, 1, 1, 3, 3, 3, 3, 3, 3]

    @Test func speakersAreFoundAndNumberedByWhoSpokeFirst() async throws {
        let heard = try await run(talk)
        #expect(heard.prints == [FakeVoices.voice(2), FakeVoices.voice(1), FakeVoices.voice(3)])
        for (second, level) in talk.enumerated() {
            let expected = [1: 1, 2: 0, 3: 2][level]
            let start = Double(second) + 0.1
            #expect(heard.speaker(from: start, to: start + 0.8) == expected, "second \(second)")
        }
        #expect(heard.speaker(from: 1000, to: 1001) == nil)
    }

    @Test func followingATrackGivesTheSameAsReadingItWhole() async throws {
        #expect(try await run(talk, pieces: [3, 11, 14, 27]) == run(talk))
    }

    @Test func someoneHeardForAMomentIsNoSpeaker() async throws {
        var seconds = [Int](repeating: 1, count: 20)
        seconds[7] = 2
        #expect(try await run(seconds).prints.count == 1)
    }

    @Test func bothSpeakersOfAShortMeetingAreFound() async throws {
        #expect(try await run([2, 2, 2, 1, 1, 1]).prints == [FakeVoices.voice(2), FakeVoices.voice(1)])
    }

    @Test func silenceHasNoSpeakers() async throws {
        #expect(try await run([0, 0, 0]) == .empty)
        #expect(try await run([]) == .empty)
    }

    @Test func aPrintSurvivesTheLibrary() throws {
        let print = try #require(VoicePrint([3, -4, 0.5]))
        #expect(try #require(VoicePrint(data: print.data)).similarity(to: print) > 0.9999)
        #expect(VoicePrint([0, 0]) == nil)
        #expect(VoicePrint([.nan, 1]) == nil)
        #expect(VoicePrint(data: Data()) == nil)
    }
}
