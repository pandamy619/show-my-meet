import Foundation

enum Track: String, Sendable, CaseIterable {
    /// Everyone else in the call.
    case app
    /// The owner.
    case microphone
}

/// Where the audio of meetings lives: `Meetings/<meeting id>/app.caf` and `microphone.caf` in the app's container.
struct RecordingFiles: Sendable {
    let root: URL

    func folder(of meeting: UUID) -> URL {
        root.appending(path: meeting.uuidString, directoryHint: .isDirectory)
    }

    func file(_ track: Track, of meeting: UUID) -> URL {
        folder(of: meeting).appending(path: "\(track.rawValue).caf", directoryHint: .notDirectory)
    }

    func prepare(_ meeting: UUID) throws {
        try FileManager.default.createDirectory(at: folder(of: meeting), withIntermediateDirectories: true)
    }

    /// Deletes the audio of one meeting. A meeting without audio is not an error.
    func delete(_ meeting: UUID) throws {
        let folder = folder(of: meeting)
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return
        }
        try FileManager.default.removeItem(at: folder)
    }
}
