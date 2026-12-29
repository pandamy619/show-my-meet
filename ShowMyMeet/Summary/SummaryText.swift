import Foundation

/// A transcript as the language model reads it: numbered remarks with the names of who said them.
struct SummaryText: Sendable, Equatable {
    /// Lines of one person in a row. Recognition divides them at every pause, which makes them hard to read.
    struct Remark: Sendable, Equatable {
        /// `SummaryText.me` or the name of a speaker.
        let author: String
        var text: String
        let start: TimeInterval
        var end: TimeInterval
    }

    /// The owner as an author.
    static let me = "Я"

    let remarks: [Remark]

    /// Longer remarks are divided, so that a number points to a place, not to a speech.
    private static let longest = 500
    private static let pause: TimeInterval = 12
    /// Sounds of listening that come between the words of someone else.
    private static let fillers: Set<String> = ["угу", "ага", "мгм", "м", "э", "uh-huh", "mhm", "hm"]

    /// - Parameter name: the name of whoever said a line of the app's track.
    init(_ lines: [TranscriptLine], name: (TranscriptLine) -> String) {
        var remarks: [Remark] = []
        for line in lines {
            let text = line.phrase.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let bare = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
            guard !text.isEmpty, !Self.fillers.contains(bare) else {
                continue
            }
            let author = line.author == .me ? Self.me : name(line)
            let goesOn = remarks.last.map { last in
                last.author == author && line.phrase.start - last.end < Self.pause
                    && last.text.count + text.count < Self.longest
            }
            if goesOn == true {
                remarks[remarks.count - 1].text += " " + text
                remarks[remarks.count - 1].end = line.phrase.end
            } else {
                remarks.append(Remark(author: author, text: text, start: line.phrase.start, end: line.phrase.end))
            }
        }
        self.remarks = remarks
    }

    /// Everyone who speaks, the owner included, by who spoke first.
    var authors: [String] {
        remarks.reduce(into: []) { if !$0.contains($1.author) { $0.append($1.author) } }
    }

    /// The remarks of a range, each with its number from 1.
    /// - Parameter owner: what the owner is called.
    func text(_ range: some Sequence<Int>, owner: String = Self.me) -> String {
        range.map { index in
            let author = remarks[index].author
            return "\(index + 1). \(author == Self.me ? owner : author): \(remarks[index].text)"
        }.joined(separator: "\n")
    }

    /// The places around some remarks. What lies between places far apart is not among them.
    func around(_ remarks: [Int], before: Int, after: Int) -> [Int] {
        self.remarks.indices.filter { index in
            remarks.contains { index >= $0 - before && index <= $0 + after }
        }
    }

    /// Ranges of about the same length, at most `letters` letters. Each begins with the last remarks of the one
    /// before: what is agreed on is
    /// often said across a border.
    func parts(letters: Int, overlap: Int) -> [Range<Int>] {
        let total = remarks.reduce(0) { $0 + $1.text.count }
        let letters = total / max(1, (total + letters - 1) / letters) + Self.longest
        var parts: [Range<Int>] = []
        var start = 0
        while start < remarks.count {
            var (end, length) = (start, 0)
            while end < remarks.count, end == start || length + remarks[end].text.count <= letters {
                length += remarks[end].text.count
                end += 1
            }
            parts.append(start..<end)
            if end == remarks.count {
                break
            }
            start = max(start + 1, end - overlap)
        }
        // A short rest would be read without what it belongs to.
        if parts.count > 1, let last = parts.last, last.count - overlap < parts[0].count / 3 {
            parts.removeLast()
            parts[parts.count - 1] = parts[parts.count - 1].lowerBound..<last.upperBound
        }
        return parts
    }
}
