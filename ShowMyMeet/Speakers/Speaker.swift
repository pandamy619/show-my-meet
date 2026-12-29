import Foundation

/// Someone on the other side of one meeting.
struct Speaker: Sendable, Identifiable, Equatable {
    let id: UUID
    /// By who spoke first, from 1.
    var number: Int
    /// Empty until the owner gives one or the voice is recognized.
    var name = ""
    /// The app gave the name by the voice; the owner has not confirmed it.
    var isRecognized = false
    /// The project's voice this one belongs to.
    var voiceID: UUID?
    /// nil once the owner deleted the voice.
    var print: VoicePrint?
    /// nil as well, and for a meeting heard before this was kept.
    var evidence: VoiceEvidence?
    /// Seconds of speech.
    var seconds = 0.0

    var displayName: String {
        name.isEmpty ? String(localized: "Speaker \(number)") : name
    }
}

/// A voice a project knows by name.
struct KnownVoice: Sendable, Identifiable, Equatable {
    let id: UUID
    let projectID: UUID
    let name: String
    let print: VoicePrint
    var evidence: VoiceEvidence?
    /// In how many meetings it was heard.
    let meetings: Int

    /// Named without asking when closer than this. A wrong name is worse than none.
    static let certain: Float = 1
    /// The name is suggested to the owner when closer than this.
    static let likely: Float = 0
    /// Below this it is most likely someone else of the same name, so the owner is asked.
    static let unlike: Float = -1
    /// Two known voices this close to each other are both possible, so the owner decides.
    private static let doubt: Float = 0.5

    /// How surely a speaker is this person: from 0 a suggestion, from 1 a certainty.
    func closeness(to print: VoicePrint, _ evidence: VoiceEvidence?) -> Float {
        Self.closeness(self.print, self.evidence, print, evidence)
    }

    /// Whether it is surely this person.
    func isCertain(_ speaker: Speaker) -> Bool {
        speaker.print.map { closeness(to: $0, speaker.evidence) >= Self.certain } ?? false
    }

    func isUnlike(_ speaker: Speaker) -> Bool {
        speaker.print.map { closeness(to: $0, speaker.evidence) < Self.unlike } ?? false
    }

    /// On real calls one person came to 63 and more in the likelihood, different people to -8 at most, or to 43 when
    /// one of them said only a few words. Without evidence the prints decide: they part people less well.
    static func closeness(
        _ one: VoicePrint, _ evidence: VoiceEvidence?, _ other: VoicePrint, _ otherEvidence: VoiceEvidence?
    ) -> Float {
        if let likelihood = otherEvidence.flatMap({ evidence?.likelihoodOfOnePerson(inAnotherMeeting: $0) }) {
            return (likelihood - 30) / 20
        }
        return (one.similarity(to: other) - 0.65) / 0.2
    }

    /// The voices heard in a meeting. One voice is one person, so it names only the speaker most like it.
    /// - Returns: known voices by the number of the speaker.
    static func recognize(_ heard: Diarization, among known: [KnownVoice]) -> [Int: KnownVoice] {
        let pairs = heard.prints.enumerated().flatMap { index, print in
            let evidence = heard.evidence.indices.contains(index) ? heard.evidence[index] : nil
            return known.map { (index: index, voice: $0, closeness: $0.closeness(to: print, evidence)) }
        }.sorted { $0.closeness > $1.closeness }
        var found: [Int: KnownVoice] = [:]
        for pair in pairs where pair.closeness >= certain {
            // Voices of one name are one person, known in two projects.
            let rival = pairs.first { $0.index == pair.index && !$0.voice.name.isSameName(as: pair.voice.name) }
            guard found[pair.index] == nil, !found.values.contains(where: { $0.name.isSameName(as: pair.voice.name) }),
                rival.map({ $0.closeness <= pair.closeness - doubt }) ?? true
            else {
                continue
            }
            found[pair.index] = pair.voice
        }
        return found
    }
}

/// Someone the owner has named in a project.
struct Person: Sendable, Equatable, Identifiable {
    var id: String { name.lowercased() }
    let name: String
    /// In how many meetings.
    let meetings: Int
    let lastMet: Date
}

extension VoicePrint {
    var data: Data { Data(numbers: values) }

    init?(data: Data) {
        self.init(data.numbers(of: Float.self))
    }
}

/// Numbers as plain bytes, for prints and word times in the library.
extension Data {
    init<Number: BinaryFloatingPoint>(numbers: [Number]) {
        self = numbers.withUnsafeBytes { Data($0) }
    }

    func numbers<Number: BinaryFloatingPoint>(of type: Number.Type) -> [Number] {
        let size = MemoryLayout<Number>.size
        var numbers = [Number](repeating: 0, count: count / size)
        _ = numbers.withUnsafeMutableBytes { copyBytes(to: $0, count: $0.count) }
        return numbers
    }
}
