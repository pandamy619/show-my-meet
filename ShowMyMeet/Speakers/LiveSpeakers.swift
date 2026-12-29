import Foundation

/// The voices of a running meeting. Their numbers may change from one look to the next; the names the owner gave stay.
struct LiveSpeakers {
    /// So much speech is enough to find a voice again.
    private static let enough: TimeInterval = 10

    private(set) var given: [GivenName] = []
    /// The names are on their way into the library.
    var isSettled = false
    private var heard = Diarization.empty
    /// By voice.
    private var recognized: [Int: String] = [:]
    /// The name of each voice, by its place in `given`.
    private var holders: [Int: Int] = [:]

    /// - Parameter lines: of the app's track.
    mutating func update(_ heard: Diarization, recognized: [Int: String], lines: [TranscriptLine]) {
        self.heard = heard
        self.recognized = recognized
        findHolders()
        collect(lines)
    }

    /// The name the owner gave the voice of a line. Another name is then right for all its lines or only for this one.
    func givenName(of line: TranscriptLine) -> String? {
        let name = voice(of: line).flatMap { holders[$0] }.map { given[$0].name } ?? given.name(of: line.phrase)
        return name?.isEmpty == false ? name : nil
    }

    /// Names whoever says a line.
    /// - Parameters:
    ///   - onlyLine: the other lines of the voice are someone else's and keep the name the owner gave them.
    ///   - isSomeoneElse: not the person whose known voice it sounds like.
    mutating func give(
        _ name: String, to line: TranscriptLine, onlyLine: Bool = false, isSomeoneElse: Bool = false
    ) {
        let time = line.phrase.start...max(line.phrase.start, line.phrase.end)
        let holder = voice(of: line).flatMap { holders[$0] }
        let before = holder.map { given[$0].name }
        if let holder, !onlyLine {
            given[holder].name = name
        }
        for index in given.indices {
            given[index].clicked.removeAll { $0 == time }
        }
        var new = GivenName(name: name, clicked: [time], isSomeoneElse: isSomeoneElse)
        if onlyLine, let before, !before.isSameName(as: name) {
            new.yieldsTo = [before]
        }
        for old in given where old.name.isSameName(as: name) {
            new.clicked += old.clicked
            new.nearby += old.nearby
            new.isSomeoneElse = isSomeoneElse || old.isSomeoneElse == true
            new.yieldsTo += old.yieldsTo.filter { onlyLine || !$0.isSameName(as: before ?? "") }
        }
        given.removeAll { $0.clicked.isEmpty || $0.name.isSameName(as: name) }
        given.append(new)
        findHolders()
    }

    /// Takes the name away: from the line alone when only the line had it, else from the voice.
    mutating func removeName(of line: TranscriptLine) {
        let own = given.name(of: line.phrase)
        guard let own, !own.isEmpty, let voice = voice(of: line), holders[voice].map({ given[$0].name }) != own else {
            give("", to: line)
            return
        }
        for index in given.indices where given[index].name == own {
            given[index].clicked.removeAll { $0.contains((line.phrase.start + line.phrase.end) / 2) }
        }
        given.removeAll(where: \.clicked.isEmpty)
        findHolders()
    }

    /// nil when nobody knows yet who says it.
    func name(of line: TranscriptLine) -> String? {
        speaker(of: line).map(\.displayName)
    }

    /// Whoever says a line, as far as is known now. nil when nobody knows yet.
    func speaker(of line: TranscriptLine) -> Speaker? {
        let own = given.name(of: line.phrase) ?? ""
        guard let voice = voice(of: line) else {
            return own.isEmpty ? nil : Speaker(id: UUID(), number: 0, name: own)
        }
        let name = holders[voice].map { given[$0].name } ?? recognized[voice] ?? ""
        return Speaker(
            id: UUID(), number: voice + 1, name: own.isEmpty ? name : own, print: heard.prints[voice],
            evidence: heard.evidence.indices.contains(voice) ? heard.evidence[voice] : nil)
    }

    /// Adds the lines nearest to the clicked ones, while the voice has only one name: two names are two people whom the
    /// app takes for one.
    private mutating func collect(_ lines: [TranscriptLine]) {
        let voices = given.map { $0.clicked.compactMap { heard.speaker(from: $0.lowerBound, to: $0.upperBound) } }
        for (voice, index) in holders where voices.filter({ $0.contains(voice) }).count == 1 {
            let own = given[index].clicked
            guard voices[index].contains(voice), !given[index].name.isEmpty else {
                continue
            }
            let near = lines.filter { $0.track == .app && self.voice(of: $0) == voice }.map {
                $0.phrase.start...max($0.phrase.start, $0.phrase.end)
            }.filter { !own.contains($0) }.map { line in
                (line, own.map { max($0.lowerBound - line.upperBound, line.lowerBound - $0.upperBound) }.min() ?? 0)
            }.sorted { $0.1 < $1.1 }
            var seconds = own.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
            given[index].nearby = near.prefix { line, _ in
                defer { seconds += line.upperBound - line.lowerBound }
                return seconds < Self.enough
            }.map(\.0)
        }
    }

    private func voice(of line: TranscriptLine) -> Int? {
        heard.speaker(from: line.phrase.start, to: line.phrase.end)
    }

    private mutating func findHolders() {
        let heard = heard
        holders = given.holders { time in
            heard.speaker(from: time.lowerBound, to: time.upperBound).map { voice in
                // A word can be too short to have a length.
                [voice: max(time.upperBound - time.lowerBound, 0.001)]
            } ?? [:]
        }
    }
}
