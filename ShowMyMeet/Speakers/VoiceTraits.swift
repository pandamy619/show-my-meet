import Accelerate
import Foundation

/// A voice in the terms of a trained model (PLDA) that knows how much one person's voice changes from remark to remark
/// and how much the voices of people differ.
struct VoiceTraits: Sendable {
    let values: [Float]
    /// For each value, how much people differ in it compared with one person.
    let spread: [Float]

    /// Reads `spread` from the parameters that come with the model.
    static func spread(at url: URL) throws -> [Float] {
        guard let data = FileManager.default.contents(atPath: url.path),
            let bytes = try JSONDecoder().decode(TraitsFile.self, from: data).tensors["psi"]?.data
        else {
            throw VoiceModelError.unreadableParameters
        }
        return bytes.numbers(of: Float.self)
    }
}

private struct TraitsFile: Decodable {
    let tensors: [String: TraitsTensor]
}

private struct TraitsTensor: Decodable {
    let data: Data

    enum CodingKeys: String, CodingKey {
        case data = "data_base64"
    }
}

/// How well several remarks fit together as the words of one person. After VBx (Brno University of Technology).
struct VoiceEvidence: Sendable, Equatable {
    /// Windows overlap and remarks of one meeting resemble each other, so each counts as less than one.
    private static let weight: Float = 0.35
    /// How strongly a further speaker has to be justified.
    private static let caution: Float = 0.8

    /// Between meetings no more than this many remarks count. A voice also sounds a little different from one meeting
    /// to the next, and with ever more remarks that difference alone would speak against one person.
    private static let most = 15

    private let count: Int
    private let sum: [Float]
    private let spread: [Float]
    /// The logarithm of the evidence for one speaker.
    private let value: Float

    private init(count: Int, sum: [Float], spread: [Float]) {
        (self.count, self.sum, self.spread) = (count, sum, spread)
        let ratio = Self.weight / Self.caution
        let precision = vDSP.add(1, vDSP.multiply(ratio * Float(count), spread))
        let fit = ratio * ratio * vDSP.sum(vDSP.divide(vDSP.square(sum), precision))
        value = Self.caution / 2 * (fit - vDSP.sum(vForce.log(precision)))
    }

    /// nil without remarks.
    init?(_ remarks: [VoiceTraits]) {
        guard let first = remarks.first else {
            return nil
        }
        let sum = remarks.dropFirst().reduce(first.values) { vDSP.add($0, $1.values) }
        self.init(count: remarks.count, sum: sum, spread: first.spread)
    }

    /// Above 0 when one person is more likely than two.
    func likelihoodOfOnePerson(with other: VoiceEvidence) -> Float {
        adding(other).value - value - other.value
    }

    /// The same for speakers of two meetings. nil when another model heard one of them.
    func likelihoodOfOnePerson(inAnotherMeeting other: VoiceEvidence) -> Float? {
        guard other.spread == spread else {
            return nil
        }
        return capped.likelihoodOfOnePerson(with: other.capped)
    }

    private var capped: VoiceEvidence {
        guard count > Self.most else {
            return self
        }
        let share = Float(Self.most) / Float(count)
        return VoiceEvidence(count: Self.most, sum: vDSP.multiply(share, sum), spread: spread)
    }

    // MARK: Voices of several meetings

    func adding(_ other: VoiceEvidence) -> VoiceEvidence {
        VoiceEvidence(count: count + other.count, sum: vDSP.add(sum, other.sum), spread: spread)
    }

    /// Takes remarks out again that were added before. nil when none are left.
    func removing(_ other: VoiceEvidence) -> VoiceEvidence? {
        guard other.spread == spread, other.count < count else {
            return nil
        }
        return VoiceEvidence(count: count - other.count, sum: vDSP.subtract(sum, other.sum), spread: spread)
    }

    /// Two speakers were one person.
    static func joined(_ one: VoiceEvidence?, _ other: VoiceEvidence?) -> VoiceEvidence? {
        guard let one, let other, one.isComparable(with: other) else {
            return one ?? other
        }
        return one.adding(other)
    }

    func isComparable(with other: VoiceEvidence) -> Bool {
        spread == other.spread
    }

    /// For the library.
    var data: Data { Data(numbers: [Float(count)] + spread + sum) }

    init?(data: Data) {
        let numbers = data.numbers(of: Float.self)
        guard let count = numbers.first, count >= 1, numbers.count > 1, numbers.count % 2 == 1,
            numbers.allSatisfy(\.isFinite)
        else {
            return nil
        }
        let half = numbers.count / 2
        self.init(count: Int(count), sum: Array(numbers[(1 + half)...]), spread: Array(numbers[1...half]))
    }
}
