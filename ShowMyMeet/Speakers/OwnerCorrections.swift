import Foundation

/// What the owner corrected in the app's track of a transcript that is made again: carried over by time, as the new
/// lines and speakers are not the old ones.
struct OwnerCorrections {
    /// The old speaker each new one took the name from.
    private(set) var successors: [UUID: UUID] = [:]

    private let lines: [TranscriptLine]
    /// Named by the owner. A name the app gave by the voice is found again by the voice.
    private let named: [UUID: Speaker]

    init(lines: [TranscriptLine], speakers: [Speaker]) {
        self.lines = lines.filter { $0.track == .app }
        named = Dictionary(
            uniqueKeysWithValues: speakers.filter { !$0.name.isEmpty && !$0.isRecognized }.map { ($0.id, $0) })
    }

    mutating func apply(to labels: inout SpeakerLabels) {
        carryNames(to: &labels)
        carryLines(to: &labels)
        let heard = Set(labels.lines.map(\.author))
        labels.speakers.removeAll { !heard.contains(.speaker($0.id)) }
        for index in labels.speakers.indices {
            labels.speakers[index].number = index + 1
        }
    }

    /// A new speaker is the old one who said most of the same.
    private mutating func carryNames(to labels: inout SpeakerLabels) {
        var takers: [UUID: Int] = [:]
        for index in labels.speakers.indices {
            let id = labels.speakers[index].id
            let shares = labels.lines.filter { $0.author == .speaker(id) }.map(shares)
                .reduce(into: [:]) { $0.merge($1, uniquingKeysWith: +) }
            guard case .speaker(let old)? = shares.max(by: { $0.value < $1.value })?.key, let speaker = named[old]
            else {
                continue
            }
            if let first = takers[old] {
                // The owner had joined them.
                labels.join(index, into: first)
            } else {
                takers[old] = index
                labels.speakers[index].name = speaker.name
                labels.speakers[index].isRecognized = false
                labels.speakers[index].voiceID = nil
                successors[id] = old
            }
        }
    }

    /// Lines given to the owner or to someone added by hand: only the owner knows about these.
    private mutating func carryLines(to labels: inout SpeakerLabels) {
        for index in labels.lines.indices {
            let line = labels.lines[index]
            let shares = shares(of: line)
            guard let most = shares.max(by: { $0.value < $1.value }),
                most.value * 2 >= line.phrase.end - line.phrase.start
            else {
                continue
            }
            if most.key == .me {
                labels.lines[index].author = .me
            }
            guard case .speaker(let old) = most.key, let name = named[old]?.name, named[old]?.print == nil else {
                continue
            }
            let known = labels.speakers.first { $0.name == name }
            let author = known ?? Speaker(id: UUID(), number: labels.speakers.count + 1, name: name)
            if known == nil {
                labels.speakers.append(author)
            }
            labels.lines[index].author = .speaker(author.id)
        }
    }

    /// For how long each old author speaks during a new line.
    private func shares(of line: TranscriptLine) -> [Author: TimeInterval] {
        lines.reduce(into: [:]) { shares, old in
            let common = min(old.phrase.end, line.phrase.end) - max(old.phrase.start, line.phrase.start)
            if common > 0 {
                shares[old.author, default: 0] += common
            }
        }
    }
}

extension SpeakerLabels {
    /// Leaves out the lines the owner deleted with their speaker.
    mutating func removeLines(at times: [ClosedRange<TimeInterval>]) {
        guard !times.isEmpty else {
            return
        }
        lines.removeAll { line in
            let (start, end) = (line.phrase.start, line.phrase.end)
            let common = times.reduce(0) { $0 + max(0, min($1.upperBound, end) - max($1.lowerBound, start)) }
            return common > 0 && common * 2 >= end - start
        }
        numberSpeakers()
    }

    /// Two speakers are one person.
    mutating func join(_ index: Int, into target: Int) {
        let (from, into) = (speakers[index], speakers[target])
        for line in lines.indices where lines[line].author == .speaker(from.id) {
            lines[line].author = .speaker(into.id)
        }
        speakers[target].print = VoicePrint.average(
            [into, from].compactMap { speaker in speaker.print.map { ($0, Float(speaker.seconds)) } })
        speakers[target].evidence = VoiceEvidence.joined(into.evidence, from.evidence)
        speakers[target].seconds += from.seconds
    }
}
