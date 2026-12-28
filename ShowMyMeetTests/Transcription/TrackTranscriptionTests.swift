import Foundation
import Synchronization
import Testing

@testable import ShowMyMeet

struct TrackTranscriptionTests {
    private func sound(_ level: Float, seconds: Double) -> [Float] {
        [Float](repeating: level, count: Int(seconds * 16_000))
    }

    private func transcribe(_ parts: [[Float]], recognizer: FakeRecognizer) async throws -> [TranscriptPhrase] {
        var phrases: [TranscriptPhrase] = []
        for case .phrases(let new) in try await outputs(parts, recognizer: recognizer) {
            phrases += new
        }
        return phrases
    }

    private func outputs(
        _ parts: [[Float]], recognizer: FakeRecognizer
    ) async throws -> [TrackTranscription.Output] {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let left = Mutex(parts)
        let writer = Mutex<TrackFileWriter?>(nil)
        let outputs = Mutex<[TrackTranscription.Output]>([])
        // Each time it waits, more sound is written, as in a meeting.
        let work = TrackTranscription(
            url: url, recognizer: recognizer, isEnded: { left.withLock { $0.isEmpty } },
            wait: {
                try left.withLock { parts in
                    let next = parts.isEmpty ? [] : parts.removeFirst()
                    try writer.withLock {
                        let open = try $0 ?? TrackFileWriter(at: url)
                        $0 = open
                        try open.write(next)
                    }
                }
            })
        try await work.run { output in
            outputs.withLock { $0.append(output) }
        }
        return outputs.withLock { $0 }
    }

    @Test func aGrowingFileIsTranscribedToItsEnd() async throws {
        let recognizer = FakeRecognizer()
        let phrases = try await transcribe(
            [sound(0.1, seconds: 1.55), sound(0.1, seconds: 0.45), sound(0.2, seconds: 1)], recognizer: recognizer)
        #expect(phrases.map(\.text) == ["1.", "1.", "2."])
        #expect(phrases.map(\.start) == [0, 1, 2])
        #expect(recognizer.sessions.withLock { $0 } == 1)
    }

    @Test func theModelRestsInSilenceAndTimesStayRight() async throws {
        let recognizer = FakeRecognizer()
        let phrases = try await transcribe(
            [sound(0, seconds: 30), sound(0.3, seconds: 1), sound(0, seconds: 60), sound(0.4, seconds: 1)],
            recognizer: recognizer)
        #expect(phrases.map(\.text) == ["3.", "4."])
        // The model starts 0.3 s before the sound that woke it.
        #expect(zip(phrases.map(\.start), [29.7, 90.7]).allSatisfy { abs($0 - $1) < 0.01 })
        #expect(recognizer.sessions.withLock { $0 } == 2)
    }

    @Test func aPhraseIsFinishedByAPauseNotByTheNextPhrase() async throws {
        // The pause is not digital silence, so the model keeps listening.
        let outputs = try await outputs(
            [sound(0.3, seconds: 1), sound(0.001, seconds: 4), sound(0.4, seconds: 1)],
            recognizer: FakeRecognizer(mark: ""))
        let first = TranscriptPhrase([RecognizedWord(text: "3", start: 0, end: 0.9)])
        let second = TranscriptPhrase([RecognizedWord(text: "4", start: 5, end: 5.9)])
        #expect(
            outputs == [
                .draft(first), .phrases([try #require(first)]), .draft(nil),
                .draft(second), .phrases([try #require(second)]), .draft(nil),
            ])
    }

    @Test func silenceNeverWakesTheModel() async throws {
        let recognizer = FakeRecognizer(fails: true)
        #expect(try await transcribe([sound(0, seconds: 20)], recognizer: recognizer).isEmpty)
        #expect(recognizer.sessions.withLock { $0 } == 0)
    }
}
