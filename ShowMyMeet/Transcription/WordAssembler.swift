import Foundation

/// Joins the pieces a speech model emits into words. "▁" at the start of a piece begins a new word.
struct WordAssembler {
    private static let boundary: Character = "\u{2581}"
    /// How long the last piece of a word is taken to last: one encoder frame.
    private static let pieceDuration: TimeInterval = 0.04
    /// A word is complete when nothing was added to it for this long.
    private static let pause: TimeInterval = 0.8

    private var text = ""
    private var start: TimeInterval = 0
    private var end: TimeInterval = 0

    /// - Returns: the word this piece has completed, if any.
    mutating func add(_ piece: String, at time: TimeInterval) -> [RecognizedWord] {
        var finished: [RecognizedWord] = []
        var piece = Substring(piece)
        if piece.first == Self.boundary {
            finished = finish()
            piece = piece.dropFirst()
        }
        // Markers such as <unk> are not speech.
        guard !piece.isEmpty, !(piece.hasPrefix("<") && piece.hasSuffix(">")) else {
            return finished
        }
        let isMark = piece.allSatisfy(\.isPunctuation)
        if text.isEmpty {
            guard !isMark else {
                // The model may set the full stop long after a word that was already returned.
                return finished + [RecognizedWord(text: String(piece), start: end, end: end)]
            }
            start = time
        }
        text += piece
        if !isMark {
            end = time + Self.pieceDuration
        }
        return finished
    }

    /// The last word before a pause: nothing follows that would complete it.
    /// - Parameter time: how far the sound was listened to.
    mutating func finish(ifSilentAt time: TimeInterval) -> [RecognizedWord] {
        time - end >= Self.pause ? finish() : []
    }

    mutating func finish() -> [RecognizedWord] {
        defer {
            text = ""
        }
        return text.isEmpty ? [] : [RecognizedWord(text: text, start: start, end: end)]
    }
}
