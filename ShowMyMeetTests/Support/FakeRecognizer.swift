import Foundation
import Synchronization

@testable import ShowMyMeet

/// Hears one word in every second of sound: "1." for a level of 0.1, "2." for 0.2 and so on.
/// Without full stops the words are "1", "2".
final class FakeRecognizer: SpeechRecognizing {
    let sessions = Mutex(0)
    let name: String
    private let fails: Bool
    private let mark: String

    init(fails: Bool = false, mark: String = ".", name: String = "fake") {
        self.name = name
        self.fails = fails
        self.mark = mark
    }

    func transcriber() async throws -> any Transcriber {
        sessions.withLock { $0 += 1 }
        if fails {
            throw FakeFailure()
        }
        return FakeTranscriber(mark: mark)
    }
}

private actor FakeTranscriber: Transcriber {
    private var samples: [Float] = []
    private var second = 0
    private let mark: String

    init(mark: String) {
        self.mark = mark
    }

    func append(_ new: [Float]) -> [RecognizedWord] {
        samples += new
        var words: [RecognizedWord] = []
        while samples.count >= 16_000 {
            let level = samples[8000]
            if level > 0.01 {
                words.append(
                    RecognizedWord(
                        text: "\(Int((level * 10).rounded()))\(mark)", start: Double(second), end: Double(second) + 0.9)
                )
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
