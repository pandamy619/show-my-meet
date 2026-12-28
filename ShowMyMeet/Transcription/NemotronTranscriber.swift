import CoreML
import Foundation

enum NemotronError: Error {
    case unreadableVocabulary
    case unexpectedOutput(String)
}

/// NVIDIA's Nemotron Unified ASR 0.6B, converted to Core ML by FluidInference.
///
/// Core ML allows one prediction at a time on a model, so this actor owns it and all tracks take turns.
actor NemotronModel {
    /// The variant with the least delay, 0.56 s.
    static let shape = StreamWindow.Shape(past: 70, chunk: 2, future: 5)

    private let encoder: MLModel
    private let network: MLModel
    private let joint: MLModel
    private let vocabulary: [String]
    private var streams: [UUID: NemotronStream] = [:]

    /// - Parameter folder: holds the `nemotron_unified_*.mlmodelc` bundles and `vocab.json`.
    init(folder: URL) async throws {
        let shape = Self.shape
        let name = "nemotron_unified_encoder_streaming_\(shape.past)_\(shape.chunk)_\(shape.future)_int8.mlmodelc"
        // The int8 encoder does not run on the GPU.
        encoder = try await Self.load(name, in: folder, units: .cpuAndNeuralEngine)
        network = try await Self.load("nemotron_unified_decoder.mlmodelc", in: folder, units: .cpuOnly)
        joint = try await Self.load(
            "nemotron_unified_joint_decision_single_step.mlmodelc", in: folder, units: .cpuOnly)
        vocabulary = try Self.vocabulary(at: folder.appending(path: "vocab.json"))
    }

    func open() throws -> UUID {
        let id = UUID()
        let decoder = try TransducerDecoder(network: network, joint: joint)
        streams[id] = try NemotronStream(encoder: encoder, decoder: decoder, vocabulary: vocabulary)
        return id
    }

    func append(_ samples: [Float], to id: UUID) throws -> [RecognizedWord] {
        try streams[id]?.append(samples) ?? []
    }

    func finish(_ id: UUID) throws -> [RecognizedWord] {
        try streams.removeValue(forKey: id)?.finish() ?? []
    }

    func close(_ id: UUID) {
        streams[id] = nil
    }

    private static func load(_ name: String, in folder: URL, units: MLComputeUnits) async throws -> MLModel {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        return try await MLModel.load(contentsOf: folder.appending(path: name), configuration: configuration)
    }

    private static func vocabulary(at url: URL) throws -> [String] {
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw NemotronError.unreadableVocabulary
        }
        let pieces = try JSONDecoder().decode([String: String].self, from: data)
        let ordered = (0..<pieces.count).compactMap { pieces[String($0)] }
        guard !ordered.isEmpty, ordered.count == pieces.count else {
            throw NemotronError.unreadableVocabulary
        }
        return ordered
    }
}

/// Live speech recognition with the Nemotron model, for one stretch of one track.
final class NemotronTranscriber: Transcriber {
    private let model: NemotronModel
    private let stream: UUID

    init(model: NemotronModel) async throws {
        self.model = model
        stream = try await model.open()
    }

    deinit {
        // Does nothing after `finish`; a track that stopped early leaves nothing behind.
        Task { [model, stream] in await model.close(stream) }
    }

    func append(_ samples: [Float]) async throws -> [RecognizedWord] {
        try await model.append(samples, to: stream)
    }

    func finish() async throws -> [RecognizedWord] {
        try await model.finish(stream)
    }
}

/// The state of one transcription. The model reads the sound in overlapping windows (`StreamWindow`); a greedy
/// transducer turns each new frame into pieces of words. Nothing said is ever revised.
private final class NemotronStream {
    /// The language prompt of the model: Russian. English terms come out as they are spoken or in Latin letters.
    private static let russian: Int32 = 11

    private let encoder: MLModel
    private let decoder: TransducerDecoder
    private let vocabulary: [String]
    private let features: SpeechFeatures
    private var window = StreamWindow(shape: NemotronModel.shape)
    private var words = WordAssembler()
    /// Sound a later step still needs, and the position of its first sample in the track.
    private var sound: [Float] = []
    private var soundStart = 0

    init(encoder: MLModel, decoder: TransducerDecoder, vocabulary: [String]) throws {
        self.encoder = encoder
        self.decoder = decoder
        self.vocabulary = vocabulary
        features = try SpeechFeatures(samples: NemotronModel.shape.samples)
    }

    func append(_ samples: [Float]) throws -> [RecognizedWord] {
        sound += samples
        return try transcribe(isFinal: false)
    }

    func finish() throws -> [RecognizedWord] {
        try transcribe(isFinal: true) + words.finish()
    }

    private func transcribe(isFinal: Bool) throws -> [RecognizedWord] {
        var found: [RecognizedWord] = []
        while let step = window.next(available: soundStart + sound.count, isFinal: isFinal) {
            found += try transcribe(step)
            let unneeded = window.firstNeededSample - soundStart
            if unneeded > 0 {
                sound.removeFirst(unneeded)
                soundStart += unneeded
            }
        }
        return found
    }

    private func transcribe(_ step: StreamWindow.Step) throws -> [RecognizedWord] {
        let local = (step.samples.lowerBound - soundStart)..<(step.samples.upperBound - soundStart)
        let input = features.compute(sound[local], endsTrack: step.endsTrack)
        let mel = MLShapedArray(scalars: input.values, shape: [1, SpeechFeatures.bands, features.frames])
        let output = try encoder.prediction(
            from: MLDictionaryFeatureProvider(dictionary: [
                "mel": MLMultiArray(mel),
                "mel_length": MLMultiArray(MLShapedArray(scalars: [Int32(input.validFrames)], shape: [1])),
                "prompt_id": MLMultiArray(MLShapedArray(scalars: [Self.russian], shape: [1])),
            ]))
        guard let encoded = output.featureValue(for: "encoder")?.multiArrayValue, encoded.shape.count == 3,
            let length = output.featureValue(for: "encoder_length")?.multiArrayValue
        else {
            throw NemotronError.unexpectedOutput("encoder")
        }
        let count = min(length[0].intValue, encoded.shape[2].intValue)
        guard let frames = window.newFrames(of: step, encoded: count) else {
            return []
        }
        // One row per dimension of the encoder, one column per frame.
        let values = MLShapedArray<Float>(converting: encoded).scalars
        let (rows, columns) = (encoded.shape[1].intValue, encoded.shape[2].intValue)
        var found: [RecognizedWord] = []
        for frame in frames {
            let time = Double((step.firstFrame + frame) * StreamWindow.Shape.frameSamples) / 16_000
            let column = (0..<rows).map { values[$0 * columns + frame] }
            for token in try decoder.decode(column) where vocabulary.indices.contains(token) {
                found += words.add(vocabulary[token], at: time)
            }
        }
        let heard = Double((step.firstFrame + frames.upperBound) * StreamWindow.Shape.frameSamples) / 16_000
        return found + words.finish(ifSilentAt: heard)
    }
}

/// Greedy decoding of a transducer: for each frame of the encoder, asks for tokens until the model says "nothing more".
private final class TransducerDecoder {
    private static let blank: Int32 = 4095
    private static let mostTokensPerFrame = 10
    private static let state = [2, 1, 640]

    /// What the prediction network made of the last token.
    private struct Prediction {
        let output: MLMultiArray
        let hidden: MLMultiArray
        let cell: MLMultiArray
    }

    private let network: MLModel
    private let joint: MLModel
    private var last: Prediction

    init(network: MLModel, joint: MLModel) throws {
        self.network = network
        self.joint = joint
        let zero = MLShapedArray<Float>(repeating: 0, shape: Self.state)
        last = try Self.predict(network, after: Self.blank, hidden: MLMultiArray(zero), cell: MLMultiArray(zero))
    }

    func decode(_ frame: [Float]) throws -> [Int] {
        let step = MLMultiArray(MLShapedArray(scalars: frame, shape: [1, frame.count, 1]))
        var tokens: [Int] = []
        for _ in 0..<Self.mostTokensPerFrame {
            let output = try joint.prediction(
                from: MLDictionaryFeatureProvider(dictionary: ["encoder_step": step, "decoder_step": last.output]))
            guard let token = output.featureValue(for: "token_id")?.multiArrayValue?[0].int32Value else {
                throw NemotronError.unexpectedOutput("joint")
            }
            guard token != Self.blank else {
                break
            }
            tokens.append(Int(token))
            last = try Self.predict(network, after: token, hidden: last.hidden, cell: last.cell)
        }
        return tokens
    }

    private static func predict(
        _ network: MLModel, after token: Int32, hidden: MLMultiArray, cell: MLMultiArray
    ) throws -> Prediction {
        let output = try network.prediction(
            from: MLDictionaryFeatureProvider(dictionary: [
                "targets": MLMultiArray(MLShapedArray(scalars: [token], shape: [1, 1])),
                "target_length": MLMultiArray(MLShapedArray<Int32>(scalars: [1], shape: [1])),
                "h_in": hidden, "c_in": cell,
            ]))
        guard let prediction = output.featureValue(for: "decoder")?.multiArrayValue,
            let hidden = output.featureValue(for: "h_out")?.multiArrayValue,
            let cell = output.featureValue(for: "c_out")?.multiArrayValue
        else {
            throw NemotronError.unexpectedOutput("decoder")
        }
        return Prediction(output: prediction, hidden: hidden, cell: cell)
    }
}
