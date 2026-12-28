import Foundation

/// Gives the lines of a transcript to the speakers found in its sound.
struct SpeakerLabels: Equatable {
    /// Less than this in the middle of someone's phrase is an inexact word time or a "yes" of the other, not a turn.
    static let shortestTurn: TimeInterval = 1
    /// Word times are not exact: when nobody is heard within a phrase, its surroundings count too.
    private static let margin: TimeInterval = 0.5

    var speakers: [Speaker] = []
    var lines: [TranscriptLine] = []

    /// - Parameters:
    ///   - lines: of the app's track, in order.
    ///   - known: voices of the meeting's project.
    init(_ lines: [TranscriptLine], heard: Diarization, known: [KnownVoice]) {
        let names = KnownVoice.recognize(heard, among: known)
        var indices: [Int: Int] = [:]
        for line in lines {
            let turns = Self.turns(of: line.phrase, in: heard)
            for (voice, phrase) in turns {
                var author = Author.others
                if let voice {
                    let index = indices[voice] ?? speakers.count
                    if index == speakers.count {
                        indices[voice] = index
                        speakers.append(
                            Speaker(
                                id: UUID(), number: index + 1, name: names[voice]?.name ?? "",
                                isRecognized: names[voice] != nil, voiceID: names[voice]?.id,
                                print: heard.prints[voice],
                                evidence: heard.evidence.indices.contains(voice) ? heard.evidence[voice] : nil))
                    }
                    speakers[index].seconds += phrase.end - phrase.start
                    author = .speaker(speakers[index].id)
                }
                let id = turns.count == 1 ? line.id : UUID()
                self.lines.append(TranscriptLine(id: id, track: line.track, phrase: phrase, author: author))
            }
        }
    }

    /// Divides a phrase where the speaker changes.
    private static func turns(of phrase: TranscriptPhrase, in heard: Diarization) -> [(Int?, TranscriptPhrase)] {
        let whole = [(voice(from: phrase.start, to: phrase.end, in: heard), phrase)]
        guard phrase.words.count > 1 else {
            return whole
        }
        var turns: [(voice: Int, words: [RecognizedWord])] = []
        for word in phrase.words {
            let voice = heard.speaker(from: word.start, to: word.end) ?? turns.last?.voice
            if let voice, voice != turns.last?.voice {
                turns.append((voice, []))
            }
            if turns.isEmpty {
                // Nobody is heard at the first words: whoever comes next said them.
                guard let voice = Self.voice(from: word.start, to: phrase.end, in: heard) else {
                    return whole
                }
                turns.append((voice, []))
            }
            turns[turns.count - 1].words.append(word)
        }
        // Short turns join their neighbour, the shortest first.
        func length(_ index: Int) -> TimeInterval {
            (turns[index].words.last?.end ?? 0) - (turns[index].words.first?.start ?? 0)
        }
        while turns.count > 1 {
            guard let short = turns.indices.min(by: { length($0) < length($1) }), length(short) < shortestTurn else {
                break
            }
            let words = turns.remove(at: short).words
            if short > 0 {
                turns[short - 1].words += words
            } else {
                turns[0].words = words + turns[0].words
            }
            if short > 0, short < turns.count, turns[short - 1].voice == turns[short].voice {
                turns[short - 1].words += turns.remove(at: short).words
            }
        }
        guard turns.count > 1 else {
            return whole
        }
        return turns.compactMap { turn in TranscriptPhrase(turn.words).map { (turn.voice, $0) } }
    }

    private static func voice(from start: TimeInterval, to end: TimeInterval, in heard: Diarization) -> Int? {
        heard.speaker(from: start, to: end) ?? heard.speaker(from: start - margin, to: end + margin)
    }
}
