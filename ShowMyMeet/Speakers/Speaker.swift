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
    /// In how many meetings it was heard.
    let meetings: Int

    /// Alike enough to be named without asking. Between synthetic recordings one person came to 0.86 and more,
    /// different people to 0.82 at most; a wrong name is worse than none.
    static let certain: Float = 0.85
    /// Alike enough to suggest the name to the owner.
    static let likely: Float = 0.65

    /// The voices heard in a meeting. One voice is one person, so it names only the speaker most like it.
    /// - Returns: known voices by the index of the print.
    static func recognize(_ prints: [VoicePrint], among known: [KnownVoice]) -> [Int: KnownVoice] {
        let pairs = prints.enumerated().flatMap { index, print in
            known.map { (index: index, voice: $0, likeness: $0.print.similarity(to: print)) }
        }
        var found: [Int: KnownVoice] = [:]
        for pair in pairs.sorted(by: { $0.likeness > $1.likeness }) where pair.likeness >= certain {
            if found[pair.index] == nil, !found.values.contains(where: { $0.id == pair.voice.id }) {
                found[pair.index] = pair.voice
            }
        }
        return found
    }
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
