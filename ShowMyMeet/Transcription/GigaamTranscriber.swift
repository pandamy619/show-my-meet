import CoreML
import Foundation

enum GigaamError: Error {
    case unreadableVocabulary
    case unexpectedModel
    case unexpectedOutput(String)
}

/// GigaAM v4 by Salute Developers, converted to Core ML by `scripts/convert_speech_model.py`.
///
/// Core ML allows one prediction at a time on a model, so this actor owns it and all tracks take turns.
actor GigaamModel {
    private let encoder: MLModel
    private let network: MLModel
    private let joint: MLModel
    private let vocabulary: [String]
    private var streams: [UUID: GigaamStream] = [:]

    /// - Parameter folder: holds `Encoder`, `Predictor` and `Joint.mlmodelc` and `vocabulary.json`.
    init(folder: URL) async throws {
        encoder = try await Self.load("Encoder", in: folder, units: .cpuAndNeuralEngine)
        network = try await Self.load("Predictor", in: folder, units: .cpuOnly)
        joint = try await Self.load("Joint", in: folder, units: .cpuOnly)
        guard let data = FileManager.default.contents(atPath: folder.appending(path: "vocabulary.json").path) else {
            throw GigaamError.unreadableVocabulary
        }
        vocabulary = try JSONDecoder().decode([String].self, from: data)
    }

    func open() throws -> UUID {
        let id = UUID()
        let decoder = try TransducerDecoder(network: network, joint: joint, blank: vocabulary.count)
        streams[id] = try GigaamStream(encoder: encoder, decoder: decoder, vocabulary: vocabulary)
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
        return try await MLModel.load(
            contentsOf: folder.appending(path: "\(name).mlmodelc"), configuration: configuration)
    }
}

/// Live speech recognition with GigaAM, for one stretch of one track.
final class GigaamTranscriber: Transcriber {
    private let model: GigaamModel
    private let stream: UUID

    init(model: GigaamModel) async throws {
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

/// The state of one transcription. The encoder reads the sound in steps of 0.64 s and remembers the 1.28 s before; a
/// greedy transducer turns each new frame into pieces of words. Nothing said is ever revised.
private final class GigaamStream {
    /// Frames of the encoder in a step.
    private static let frames = 16
    private static let secondsPerFrame = 0.04
    /// Frames of the encoder it remembers.
    private static let past = 32
    private static let stepSamples = 10_240
    /// The spectrum of the last frame reaches a little into the next step.
    private static let neededSamples = SpeechFeatures.samples(frames: 4 * frames)
    /// Silence after the end, so that the model lets go of the last word.
    private static let tail = 5120

    private let encoder: MLModel
    private let decoder: TransducerDecoder
    private let vocabulary: [String]
    private let features: SpeechFeatures
    private var memory: [MLMultiArray]
    private var words = WordAssembler()
    /// Sound that was not enough for a step yet.
    private var sound: [Float] = []
    private var steps = 0

    init(encoder: MLModel, decoder: TransducerDecoder, vocabulary: [String]) throws {
        self.encoder = encoder
        self.decoder = decoder
        self.vocabulary = vocabulary
        features = try SpeechFeatures()
        let inputs = encoder.modelDescription.inputDescriptionsByName
        memory = (0..<inputs.count).compactMap { index in
            inputs["memory_\(index)"]?.multiArrayConstraint.map {
                MLMultiArray(MLShapedArray<Float>(repeating: 0, shape: $0.shape.map(\.intValue)))
            }
        }
        // All inputs but the spectrogram and what is known of the past.
        guard memory.count == inputs.count - 2 else {
            throw GigaamError.unexpectedModel
        }
    }

    func append(_ samples: [Float]) throws -> [RecognizedWord] {
        sound += samples
        var found: [RecognizedWord] = []
        while sound.count >= Self.neededSamples {
            found += try step()
        }
        return found
    }

    func finish() throws -> [RecognizedWord] {
        guard steps > 0 || !sound.isEmpty else {
            return []
        }
        let left = (sound.count + Self.tail + Self.stepSamples - 1) / Self.stepSamples
        let whole = (left - 1) * Self.stepSamples + Self.neededSamples
        sound += [Float](repeating: 0, count: max(0, whole - sound.count))
        var found: [RecognizedWord] = []
        for _ in 0..<left {
            found += try step()
        }
        return found + words.finish()
    }

    private func step() throws -> [RecognizedWord] {
        let spectrogram = features.compute(sound.prefix(Self.neededSamples))
        sound.removeFirst(Self.stepSamples)
        let known = min(Self.past, steps * Self.frames)
        var input: [String: Any] = [
            "mel": MLMultiArray(
                MLShapedArray(scalars: spectrogram, shape: [1, SpeechFeatures.bands, 4 * Self.frames])),
            "known": MLMultiArray(
                MLShapedArray<Float>(
                    scalars: (0..<Self.past).map { $0 < Self.past - known ? 0 : 1 }, shape: [1, Self.past])),
        ]
        for (index, value) in memory.enumerated() {
            input["memory_\(index)"] = value
        }
        let output = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: input))
        let new = memory.indices.compactMap { output.featureValue(for: "new_memory_\($0)")?.multiArrayValue }
        guard let encoded = output.featureValue(for: "encoded")?.multiArrayValue, new.count == memory.count else {
            throw GigaamError.unexpectedOutput("encoder")
        }
        memory = new
        let start = Double(steps * Self.frames) * Self.secondsPerFrame
        steps += 1
        var found: [RecognizedWord] = []
        let tokens = try decoder.decode(encoded, frames: Self.frames)
        for (token, frame) in tokens where vocabulary.indices.contains(token) {
            found += words.add(vocabulary[token], at: start + Double(frame) * Self.secondsPerFrame)
        }
        return found + words.finish(ifSilentAt: Double(steps * Self.frames) * Self.secondsPerFrame)
    }
}

/// Greedy decoding of a transducer: for each frame of the encoder, asks for tokens until the model says "nothing more".
private final class TransducerDecoder {
    private static let mostTokensPerFrame = 10
    private static let state = [1, 1, 320]

    /// What the prediction network made of the last token.
    private struct Prediction {
        let output: MLMultiArray
        let hidden: MLMultiArray
        let cell: MLMultiArray
    }

    private let network: MLModel
    private let joint: MLModel
    private let blank: Int
    private var last: Prediction

    init(network: MLModel, joint: MLModel, blank: Int) throws {
        self.network = network
        self.joint = joint
        self.blank = blank
        let zero = MLShapedArray<Float>(repeating: 0, shape: Self.state)
        last = try Self.predict(network, after: blank, hidden: MLMultiArray(zero), cell: MLMultiArray(zero))
    }

    /// - Returns: tokens with the frames of the step they were said in.
    func decode(_ encoded: MLMultiArray, frames: Int) throws -> [(token: Int, frame: Int)] {
        var found: [(token: Int, frame: Int)] = []
        var frame = 0
        var here = 0
        while frame < frames {
            // The best token of every frame at once. They hold until the first that is not blank.
            let output = try joint.prediction(
                from: MLDictionaryFeatureProvider(dictionary: ["encoded": encoded, "predicted": last.output]))
            guard let array = output.featureValue(for: "tokens")?.multiArrayValue, array.count == frames else {
                throw GigaamError.unexpectedOutput("joint")
            }
            let tokens = MLShapedArray<Int32>(converting: array).scalars.map(Int.init)
            guard let next = (frame..<frames).first(where: { tokens[$0] != blank }) else {
                break
            }
            here = next == frame ? here + 1 : 1
            frame = next
            found.append((tokens[frame], frame))
            last = try Self.predict(network, after: tokens[frame], hidden: last.hidden, cell: last.cell)
            if here >= Self.mostTokensPerFrame {
                frame += 1
                here = 0
            }
        }
        return found
    }

    private static func predict(
        _ network: MLModel, after token: Int, hidden: MLMultiArray, cell: MLMultiArray
    ) throws -> Prediction {
        let output = try network.prediction(
            from: MLDictionaryFeatureProvider(dictionary: [
                "token": MLMultiArray(MLShapedArray(scalars: [Int32(token)], shape: [1, 1])),
                "hidden": hidden, "cell": cell,
            ]))
        guard let prediction = output.featureValue(for: "predicted")?.multiArrayValue,
            let hidden = output.featureValue(for: "new_hidden")?.multiArrayValue,
            let cell = output.featureValue(for: "new_cell")?.multiArrayValue
        else {
            throw GigaamError.unexpectedOutput("predictor")
        }
        return Prediction(output: prediction, hidden: hidden, cell: cell)
    }
}
