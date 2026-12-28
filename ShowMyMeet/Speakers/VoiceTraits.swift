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
struct VoiceEvidence {
    /// Windows overlap and remarks of one meeting resemble each other, so each counts as less than one.
    private static let weight: Float = 0.35
    /// How strongly a further speaker has to be justified.
    private static let caution: Float = 0.8

    private let count: Int
    private let sum: [Float]
    private let spread: [Float]
    /// The logarithm of the evidence for one speaker.
    let value: Float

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
        let both = VoiceEvidence(count: count + other.count, sum: vDSP.add(sum, other.sum), spread: spread)
        return both.value - value - other.value
    }
}
