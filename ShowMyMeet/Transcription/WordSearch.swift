import Foundation

/// Words to find in what was said. A word is found by its beginning and in other forms: "нагрузка" finds "нагрузке".
struct WordSearch: Sendable, Equatable {
    /// Every one has to be in the text, in any order.
    private let words: [Word]

    /// nil until there are two letters to look for.
    init?(_ typed: String) {
        words = typed.wordRanges.map { Word(typed[$0]) }
        guard words.reduce(0, { $0 + $1.text.count }) > 1 else {
            return nil
        }
    }

    /// Where the words are, in order. Empty when one of them is missing.
    func ranges(in text: String) -> [Range<String.Index>] {
        var missing = Set(words.indices)
        let found = text.wordRanges.filter { range in
            let said = Word(text[range])
            let matching = words.indices.filter { words[$0].finds(said) }
            missing.subtract(matching)
            return !matching.isEmpty
        }
        return missing.isEmpty ? found : []
    }
}

private struct Word: Sendable, Equatable {
    /// Of nouns and adjectives, and of English words.
    private static let endings = """
        а я о е и ы у ю ь й ов ев ей ам ям ах ях ами ями ом ем ой ою ею ью ия ии ию ие ий ием иям иях иями \
        ый ая яя ое ее ые ого его ому ему ым им ую юю ых их ыми ими s es e ed ing
        """.split(separator: " ")
    /// Of verbs. Many nouns end the same way, so more of the word has to be left.
    private static let verbEndings = """
        ть ет ут ют ит ат ят ешь ишь ете ите ать ять ить еть ал ала ало али ял яла яло яли ил ила ило или ел ела ело \
        ели ает яет ают яют аем яем аю яю
        """.split(separator: " ")

    let text: String

    init(_ word: Substring) {
        text = word.lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    func finds(_ said: Word) -> Bool {
        if text == said.text || text.count > 1 && said.text.hasPrefix(text) {
            return true
        }
        return text.first == said.text.first && !stems.isDisjoint(with: said.stems)
    }

    /// The word without each ending it may have.
    private var stems: Set<String> {
        let isReflexive = text.count > 5 && (text.hasSuffix("ся") || text.hasSuffix("сь"))
        let word = isReflexive ? String(text.dropLast(2)) : text
        var stems: Set = [word]
        for (endings, shortest) in [(Self.endings, 3), (Self.verbEndings, 4)] {
            for ending in endings where word.count - ending.count >= shortest && word.hasSuffix(ending) {
                stems.insert(String(word.dropLast(ending.count)))
            }
        }
        // звонок, звонка; конец, конца.
        if word.count > 4, let last = word.last, ["ок", "ек", "ец"].contains(where: word.hasSuffix) {
            stems.insert(word.dropLast(2) + String(last))
        }
        return stems
    }
}

extension String {
    fileprivate var wordRanges: [Range<Index>] {
        var ranges: [Range<Index>] = []
        enumerateSubstrings(in: startIndex..., options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            ranges.append(range)
        }
        return ranges
    }
}

/// The lines a search found, and the one that is shown.
struct FoundLines: Equatable {
    private(set) var lines: [UUID] = []
    /// nil when the owner went to another place meanwhile.
    var current: UUID?
    private var search: WordSearch?

    /// From 1.
    var place: Int? { current.flatMap(lines.firstIndex).map { $0 + 1 } }

    /// - Parameter lines: in order. They may change while the same words are looked for: a call goes on.
    mutating func update(_ lines: [UUID], for search: WordSearch?) {
        // With nothing found before, the transcript may have been loaded only now.
        if current.map({ !lines.contains($0) }) ?? (search != self.search || self.lines.isEmpty) {
            current = lines.first
        }
        self.lines = lines
        self.search = search
    }

    /// Goes to the next or the previous line, and around the ends.
    mutating func step(by step: Int) {
        guard !lines.isEmpty else {
            return
        }
        let index = current.flatMap(lines.firstIndex).map { $0 + step } ?? (step > 0 ? 0 : -1)
        current = lines[(index + lines.count) % lines.count]
    }
}
