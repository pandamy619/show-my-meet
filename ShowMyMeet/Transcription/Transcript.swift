import Foundation

struct RecognizedWord: Sendable, Equatable {
    let text: String
    /// Seconds from the beginning of the track.
    let start: TimeInterval
    let end: TimeInterval

    /// A punctuation mark that came after its word was returned.
    var isMark: Bool { !text.isEmpty && text.allSatisfy(\.isPunctuation) }
}

/// A phrase of one speaker on one track.
struct TranscriptPhrase: Sendable, Equatable {
    let start: TimeInterval
    let end: TimeInterval
    let text: String
    /// Its words, to divide the phrase where the speaker changes. Empty for phrases saved by earlier builds.
    var words: [RecognizedWord] = []

    init(start: TimeInterval, end: TimeInterval, text: String) {
        (self.start, self.end, self.text) = (start, end, text)
    }

    /// nil without words.
    init?(_ words: [RecognizedWord]) {
        guard let first = words.first, let last = words.last else {
            return nil
        }
        self.init(start: first.start, end: last.end, text: words.map(\.text).joined(separator: " "))
        self.words = words
    }
}

/// Turns the sound of one track into words, in order. Words that were returned do not change any more.
protocol Transcriber: Sendable {
    /// - Parameter samples: the next mono samples at 16 kHz.
    func append(_ samples: [Float]) async throws -> [RecognizedWord]
    /// The words still held back, once the track has ended.
    func finish() async throws -> [RecognizedWord]
}

/// Joins words into phrases. A phrase ends with a sentence, a pause, or when it grows too long to read.
struct PhraseBuilder {
    static let pause: TimeInterval = 0.8
    static let longest: TimeInterval = 20

    private var words: [RecognizedWord] = []

    /// The phrase that is still being spoken.
    var draft: TranscriptPhrase? { TranscriptPhrase(words) }

    /// - Returns: phrases that are complete now.
    mutating func add(_ new: [RecognizedWord]) -> [TranscriptPhrase] {
        var finished: [TranscriptPhrase] = []
        for word in new {
            if word.isMark {
                // Without a word it belongs to a phrase that is already finished.
                guard let last = words.popLast() else {
                    continue
                }
                words.append(RecognizedWord(text: last.text + word.text, start: last.start, end: last.end))
            } else {
                if startsNewPhrase(word) {
                    finished += flush()
                }
                words.append(word)
            }
            if let end = word.text.last, ".?!…".contains(end) {
                finished += flush()
            }
        }
        return finished
    }

    /// Ends the phrase when nothing was said for a while, or at the end of the track.
    mutating func flush() -> [TranscriptPhrase] {
        defer {
            words = []
        }
        return TranscriptPhrase(words).map { [$0] } ?? []
    }

    /// Ends the phrase if its last word is at least a pause before `time`.
    mutating func flush(ifSilentAt time: TimeInterval) -> [TranscriptPhrase] {
        guard let last = words.last, time - last.end >= Self.pause else {
            return []
        }
        return flush()
    }

    private func startsNewPhrase(_ word: RecognizedWord) -> Bool {
        guard let first = words.first, let last = words.last else {
            return false
        }
        return word.start - last.end >= Self.pause || word.end - first.start > Self.longest
    }
}
