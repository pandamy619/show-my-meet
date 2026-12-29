import Foundation

/// A name the owner gave while the meeting ran. Voices are grouped and numbered anew every few seconds then, and two
/// people may be one voice at first, so the name holds on to the lines it was given to.
struct GivenName: Codable, Sendable, Equatable {
    /// Empty when the owner took a name away that the app gave by the voice.
    var name: String
    /// The lines the owner clicked. They have this name whatever their voice.
    var clicked: [ClosedRange<TimeInterval>]
    /// Other lines of the same voice, near the clicked ones: a short line is easily taken for someone else's.
    var nearby: [ClosedRange<TimeInterval>] = []
    /// The names that keep their voice when a line of it gets this one: the app takes two people for one.
    var yieldsTo: [String] = []
    /// The owner was asked and said that the known voice this one sounds like is another person's. Optional, because
    /// earlier builds did not write it.
    var isSomeoneElse: Bool?
}

extension [GivenName] {
    /// The name the owner gave to exactly this line.
    func name(of phrase: TranscriptPhrase) -> String? {
        last { $0.clicked.contains { $0.contains((phrase.start + phrase.end) / 2) } }?.name
    }

    /// Which voice has which name now. A name goes to the voice that says most of its lines, and to every other voice
    /// with a line the owner clicked. Of several names for one voice the one with most of its lines stays.
    /// - Parameter voices: for how long each voice speaks within a time.
    /// - Returns: the place of the name in this list by voice.
    func holders<Voice: Hashable>(_ voices: (ClosedRange<TimeInterval>) -> [Voice: TimeInterval]) -> [Voice: Int] {
        var best: [Voice: (index: Int, seconds: TimeInterval)] = [:]
        for (index, given) in enumerated() {
            let shares = (given.clicked + given.nearby).map(voices).reduce(into: [:]) {
                $0.merge($1, uniquingKeysWith: +)
            }
            var own = Set(given.clicked.compactMap { voices($0).max { $0.value < $1.value }?.key })
            if let most = shares.max(by: { $0.value < $1.value })?.key {
                own.insert(most)
            }
            for voice in own {
                let seconds = shares[voice] ?? 0
                if let rival = best[voice] {
                    let yields = given.yieldsTo.contains(self[rival.index].name)
                    let isYieldedTo = self[rival.index].yieldsTo.contains(given.name)
                    guard !yields, isYieldedTo || seconds >= rival.seconds else {
                        continue
                    }
                }
                best[voice] = (index, seconds)
            }
        }
        return best.mapValues(\.index)
    }
}

extension SpeakerLabels {
    /// Gives the speakers the names the owner chose while the meeting ran. Speakers of one such name are one person.
    /// - Returns: the speakers named by the owner.
    mutating func apply(_ names: [GivenName]) -> Set<UUID> {
        guard !names.isEmpty else {
            return []
        }
        let holders = names.holders { time in
            lines.reduce(into: [UUID: TimeInterval]()) { shares, line in
                let common = min(line.phrase.end, time.upperBound) - max(line.phrase.start, time.lowerBound)
                if case .speaker(let id) = line.author, common >= 0 {
                    // A word can be too short to have a length.
                    shares[id, default: 0] += max(common, 0.001)
                }
            }
        }
        for index in speakers.indices {
            if let holder = holders[speakers[index].id] {
                speakers[index].name = names[holder].name
                speakers[index].isRecognized = false
                speakers[index].voiceID = nil
            }
        }
        var named: Set<UUID> = []
        for id in speakers.map(\.id) where holders[id] != nil {
            guard let index = speakers.firstIndex(where: { $0.id == id }), !speakers[index].name.isEmpty else {
                continue
            }
            let name = speakers[index].name
            let same = Set(speakers.filter { $0.id != id && $0.name.isSameName(as: name) }.map(\.id))
            for (other, speaker) in speakers.enumerated() where same.contains(speaker.id) {
                join(other, into: index)
            }
            speakers.removeAll { same.contains($0.id) }
            named.subtract(same)
            named.insert(id)
        }
        giveClickedLines(names)
        numberSpeakers()
        return named.intersection(speakers.map(\.id))
    }

    /// The lines the owner clicked have the name even when the app takes their voice for another one.
    private mutating func giveClickedLines(_ names: [GivenName]) {
        for index in lines.indices {
            guard let name = names.name(of: lines[index].phrase), !name.isEmpty else {
                continue
            }
            let known = speakers.first { $0.name.isSameName(as: name) }
            // Without a print: a line or two are too little to know a voice by.
            let speaker = known ?? Speaker(id: UUID(), number: 0, name: name)
            if known == nil {
                speakers.append(speaker)
            }
            lines[index].author = .speaker(speaker.id)
        }
    }

    /// Numbers the speakers by who spoke first. Whoever has no line left is gone.
    mutating func numberSpeakers() {
        var order: [UUID] = []
        for case .speaker(let id) in lines.map(\.author) where !order.contains(id) {
            order.append(id)
        }
        speakers = order.compactMap { id in speakers.first { $0.id == id } }
        for index in speakers.indices {
            speakers[index].number = index + 1
        }
    }
}
