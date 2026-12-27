import CoreML
import Foundation

/// Makes transcribers. Each transcribes one stretch of one track.
protocol SpeechRecognizing: Sendable {
    func transcriber() async throws -> any Transcriber
}

/// The speech model the app carries. Loaded when the first meeting needs it and then shared by all tracks.
actor SpeechModel: SpeechRecognizing {
    private let folder: URL
    private var loading: Task<NemotronModel, any Error>?

    /// nil when the app was built without the model (`make model`).
    init?(bundle: Bundle) {
        guard let folder = bundle.resourceURL?.appending(path: "SpeechModel", directoryHint: .isDirectory),
            FileManager.default.fileExists(atPath: folder.appending(path: "vocab.json").path)
        else {
            return nil
        }
        self.folder = folder
    }

    func transcriber() async throws -> any Transcriber {
        let folder = folder
        let task = loading ?? Task { try await NemotronModel(folder: folder) }
        loading = task
        do {
            return try await NemotronTranscriber(model: try await task.value)
        } catch {
            // The next meeting tries again.
            loading = nil
            throw error
        }
    }
}
