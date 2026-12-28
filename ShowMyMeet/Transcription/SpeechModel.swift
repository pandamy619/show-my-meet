import CoreML
import Foundation

/// Makes transcribers. Each transcribes one stretch of one track.
protocol SpeechRecognizing: Sendable {
    /// Names the model in the library. Meetings another one transcribed are transcribed again.
    var name: String { get }
    func transcriber() async throws -> any Transcriber
}

/// The speech model the app carries. Loaded when the first meeting needs it and then shared by all tracks.
actor SpeechModel: SpeechRecognizing {
    /// The second part changes when voices are heard in a new way: meetings then also get what that needs.
    let name = "gigaam-v4 voices-2"
    private let folder: URL
    private var loading: Task<GigaamModel, any Error>?

    /// nil when the app was built without the model (`make model`).
    init?(bundle: Bundle) {
        guard let folder = bundle.resourceURL?.appending(path: "SpeechModel/speech", directoryHint: .isDirectory),
            FileManager.default.fileExists(atPath: folder.appending(path: "vocabulary.json").path)
        else {
            return nil
        }
        self.folder = folder
    }

    func transcriber() async throws -> any Transcriber {
        let folder = folder
        let task = loading ?? Task { try await GigaamModel(folder: folder) }
        loading = task
        do {
            return try await GigaamTranscriber(model: try await task.value)
        } catch {
            // The next meeting tries again.
            loading = nil
            throw error
        }
    }
}
