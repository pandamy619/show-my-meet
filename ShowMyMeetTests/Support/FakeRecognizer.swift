import Foundation
import Synchronization

@testable import ShowMyMeet

/// Hears one word in every second of sound: "1." for a level of 0.1, "2." for 0.2 and so on.
final class FakeRecognizer: SpeechRecognizing {
    let sessions = Mutex(0)
    private let fails: Bool

    init(fails: Bool = false) {
        self.fails = fails
    }

    func transcriber() async throws -> any Transcriber {
        sessions.withLock { $0 += 1 }
        if fails {
            throw FakeFailure()
        }
        return FakeTranscriber()
    }
}

private actor FakeTranscriber: Transcriber {
    private var samples: [Float] = []
    private var second = 0

    func append(_ new: [Float]) -> [RecognizedWord] {
        samples += new
        var words: [RecognizedWord] = []
        while samples.count >= 16_000 {
            let level = samples[8000]
            if level > 0.01 {
                words.append(
                    RecognizedWord(
                        text: "\(Int((level * 10).rounded())).", start: Double(second), end: Double(second) + 0.9))
            }
            samples.removeFirst(16_000)
            second += 1
        }
        return words
    }

    func finish() -> [RecognizedWord] {
        samples.count > 8000 ? append([Float](repeating: 0, count: 16_000 - samples.count)) : []
    }
}
