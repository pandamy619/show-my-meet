import Foundation

/// Joins the pieces a speech model emits into words. "▁" at the start of a piece begins a new word.
struct WordAssembler {
    private static let boundary: Character = "\u{2581}"
    /// How long the last piece of a word is taken to last: one encoder frame.
    private static let pieceDuration: TimeInterval = 0.08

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
        guard !(piece.hasPrefix("<") && piece.hasSuffix(">")) else {
            return finished
        }
        if text.isEmpty {
            start = time
        }
        text += piece
        end = time + Self.pieceDuration
        return finished
    }

    mutating func finish() -> [RecognizedWord] {
        defer {
            text = ""
        }
        return text.isEmpty ? [] : [RecognizedWord(text: text, start: start, end: end)]
    }
}
