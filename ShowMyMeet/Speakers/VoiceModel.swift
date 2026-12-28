import Accelerate
import CoreML
import Foundation

/// Finds out who speaks when within ten seconds of sound, and turns a voice into numbers that can be compared.
protocol VoiceAnalyzing: Sendable {
    /// For each window: whether each of up to three voices speaks in each frame.
    func activity(in windows: [[Float]]) async throws -> [VoiceActivity]
    /// The voice that speaks in the frames of `mask`.
    func voice(in window: [Float], mask: [Float]) async throws -> HeardVoice
}

/// Up to three voices in one window, frame by frame. The voices have no names: voice 0 of the next window may be
/// someone else.
struct VoiceActivity: Sendable, Equatable {
    static let windowSamples = 160_000
    static let frames = 589
    static let voices = 3
    static let secondsPerFrame = 10.0 / Double(frames)

    static let silence = VoiceActivity(
        speaks: [[Bool]](repeating: [Bool](repeating: false, count: frames), count: voices))

    /// One row per voice.
    var speaks: [[Bool]]
}

/// A voice as a point: prints of one person are close to each other. Always of length 1.
struct VoicePrint: Sendable, Equatable {
    let values: [Float]

    /// nil for a vector without direction or with broken numbers.
    init?(_ raw: [Float]) {
        let length = raw.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length.isFinite, length > 0 else {
            return nil
        }
        values = raw.map { $0 / length }
    }

    /// 1 for the same direction, about 0 for unrelated voices.
    func similarity(to other: VoicePrint) -> Float {
        values.count == other.values.count ? vDSP.dot(values, other.values) : 0
    }

    /// The middle of several prints, by weight.
    static func average(_ prints: [(print: VoicePrint, weight: Float)]) -> VoicePrint? {
        guard let first = prints.first else {
            return nil
        }
        var sum = [Float](repeating: 0, count: first.print.values.count)
        for (print, weight) in prints where print.values.count == sum.count {
            for index in sum.indices {
                sum[index] += print.values[index] * weight
            }
        }
        return VoicePrint(sum)
    }
}

/// What the models make of one voice in one window.
struct HeardVoice: Sendable {
    /// To recognize the voice in other meetings.
    let print: VoicePrint
    /// To tell the voices of one meeting apart.
    let traits: VoiceTraits
}

enum VoiceModelError: Error {
    case unexpectedOutput(String)
    case unreadableParameters
}

/// The pyannote Community-1 models in Core ML, converted by FluidInference (THIRD_PARTY_NOTICES.md). An actor, because
/// Core ML allows one prediction at a time on a model.
actor VoiceModel: VoiceAnalyzing {
    private static let batch = 32
    private static let features = 998
    /// Which voices speak in each of the model's seven classes.
    private static let classes: [Set<Int>] = [[], [0], [1], [2], [0, 1], [0, 2], [1, 2]]

    private struct Models {
        let segmentation: MLModel
        let spectrum: MLModel
        let embedding: MLModel
        let traits: MLModel
        let spread: [Float]
    }

    private let folder: URL
    private var loaded: Models?

    /// - Parameter folder: holds `Segmentation`, `FBank`, `Embedding`, `PldaRho.mlmodelc` and `plda-parameters.json`.
    ///   They are loaded when first needed.
    init(folder: URL) {
        self.folder = folder
    }

    /// nil when the app was built without the models (`make model`).
    init?(bundle: Bundle) {
        guard let folder = bundle.resourceURL?.appending(path: "SpeechModel/voices", directoryHint: .isDirectory),
            FileManager.default.fileExists(atPath: folder.appending(path: "PldaRho.mlmodelc").path)
        else {
            return nil
        }
        self.init(folder: folder)
    }

    private func models() async throws -> Models {
        if let loaded {
            return loaded
        }
        let models = Models(
            segmentation: try await Self.load("Segmentation", in: folder),
            spectrum: try await Self.load("FBank", in: folder),
            embedding: try await Self.load("Embedding", in: folder),
            traits: try await Self.load("PldaRho", in: folder, units: .cpuOnly),
            spread: try VoiceTraits.spread(at: folder.appending(path: "plda-parameters.json")))
        loaded = models
        return models
    }

    private static func load(
        _ name: String, in folder: URL, units: MLComputeUnits = .all
    ) async throws -> MLModel {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        return try await MLModel.load(
            contentsOf: folder.appending(path: "\(name).mlmodelc"), configuration: configuration)
    }

    func activity(in windows: [[Float]]) async throws -> [VoiceActivity] {
        let models = try await models()
        var result: [VoiceActivity] = []
        for start in stride(from: 0, to: windows.count, by: Self.batch) {
            let batch = Array(windows[start..<min(start + Self.batch, windows.count)])
            // An app's track is digitally silent while nobody speaks.
            result +=
                batch.allSatisfy { vDSP.maximumMagnitude($0) < 0.0001 }
                ? batch.map { _ in .silence } : try Self.activity(batch, models)
        }
        return result
    }

    private static func activity(_ windows: [[Float]], _ models: Models) throws -> [VoiceActivity] {
        var sound: [Float] = []
        sound.reserveCapacity(Self.batch * VoiceActivity.windowSamples)
        for window in windows {
            sound += Self.padded(window)
        }
        sound += [Float](repeating: 0, count: Self.batch * VoiceActivity.windowSamples - sound.count)
        let input = MLMultiArray(
            MLShapedArray(scalars: sound, shape: [Self.batch, 1, VoiceActivity.windowSamples]))
        let output = try models.segmentation.prediction(
            from: MLDictionaryFeatureProvider(dictionary: ["audio": input]))
        guard let array = output.featureValue(for: "log_probs")?.multiArrayValue,
            array.shape.map(\.intValue) == [Self.batch, VoiceActivity.frames, Self.classes.count]
        else {
            throw VoiceModelError.unexpectedOutput("log_probs")
        }
        let values = MLShapedArray<Float>(converting: array).scalars
        return windows.indices.map { window in
            var speaks = [[Bool]](
                repeating: [Bool](repeating: false, count: VoiceActivity.frames), count: VoiceActivity.voices)
            for frame in 0..<VoiceActivity.frames {
                let start = (window * VoiceActivity.frames + frame) * Self.classes.count
                let scores = values[start..<start + Self.classes.count]
                let best = (scores.indices.max { scores[$0] < scores[$1] } ?? start) - start
                for voice in Self.classes[best] {
                    speaks[voice][frame] = true
                }
            }
            return VoiceActivity(speaks: speaks)
        }
    }

    func voice(in window: [Float], mask: [Float]) async throws -> HeardVoice {
        try Self.voice(window, mask, try await models())
    }

    /// Not async: Core ML's async prediction would let two run on one model at once.
    private static func voice(_ window: [Float], _ mask: [Float], _ models: Models) throws -> HeardVoice {
        let sound = MLMultiArray(
            MLShapedArray(scalars: only(mask, of: window), shape: [1, 1, VoiceActivity.windowSamples]))
        let spectrum = try models.spectrum.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio": sound]))
        guard let features = spectrum.featureValue(for: "fbank_features")?.multiArrayValue,
            features.count == 80 * Self.features
        else {
            throw VoiceModelError.unexpectedOutput("fbank_features")
        }
        let input = MLMultiArray(
            MLShapedArray(
                scalars: MLShapedArray<Float>(converting: features).scalars, shape: [1, 1, 80, Self.features]))
        let weights = MLMultiArray(MLShapedArray(repeating: 1, shape: [1, VoiceActivity.frames]))
        let output = try models.embedding.prediction(
            from: MLDictionaryFeatureProvider(dictionary: ["fbank_features": input, "weights": weights]))
        guard let array = output.featureValue(for: "embedding")?.multiArrayValue else {
            throw VoiceModelError.unexpectedOutput("embedding")
        }
        let embedding = MLShapedArray<Float>(converting: array).scalars
        guard let print = VoicePrint(embedding) else {
            throw VoiceModelError.unexpectedOutput("embedding")
        }
        let raw = MLMultiArray(MLShapedArray(scalars: embedding, shape: [1, embedding.count]))
        let traits = try models.traits.prediction(from: MLDictionaryFeatureProvider(dictionary: ["embeddings": raw]))
        guard let array = traits.featureValue(for: "rho")?.multiArrayValue, array.count == models.spread.count else {
            throw VoiceModelError.unexpectedOutput("rho")
        }
        let values = MLShapedArray<Float>(converting: array).scalars
        return HeardVoice(print: print, traits: VoiceTraits(values: values, spread: models.spread))
    }

    /// The sound of the frames in `mask`, repeated until it fills the window. The features are relative to the whole
    /// window, so silence or another voice in it would change the print.
    private static func only(_ mask: [Float], of window: [Float]) -> [Float] {
        var speech: [Float] = []
        for frame in mask.indices where mask[frame] > 0 {
            let start = min(frame * VoiceActivity.windowSamples / VoiceActivity.frames, window.count)
            let end = min((frame + 1) * VoiceActivity.windowSamples / VoiceActivity.frames, window.count)
            speech += window[start..<end]
        }
        guard !speech.isEmpty else {
            return padded(window)
        }
        var filled: [Float] = []
        filled.reserveCapacity(VoiceActivity.windowSamples + speech.count)
        while filled.count < VoiceActivity.windowSamples {
            filled += speech
        }
        return Array(filled.prefix(VoiceActivity.windowSamples))
    }

    private static func padded(_ window: [Float]) -> [Float] {
        window + [Float](repeating: 0, count: max(0, VoiceActivity.windowSamples - window.count))
    }
}
