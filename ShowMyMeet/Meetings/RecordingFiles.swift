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

    /// Whether the sound of a meeting is all there.
    func hasAudio(of meeting: UUID) -> Bool {
        Track.allCases.allSatisfy { FileManager.default.fileExists(atPath: file($0, of: meeting).path) }
    }

    func prepare(_ meeting: UUID) throws {
        try FileManager.default.createDirectory(at: folder(of: meeting), withIntermediateDirectories: true)
    }

    /// Bytes of audio of one meeting.
    func size(of meeting: UUID) -> Int64 {
        Track.allCases.reduce(0) { sum, track in
            let size = try? file(track, of: meeting).resourceValues(forKeys: [.totalFileAllocatedSizeKey])
            return sum + Int64(size?.totalFileAllocatedSize ?? 0)
        }
    }

    /// Deletes the sound but keeps the levels: the meeting still shows its strip.
    func deleteAudio(of meeting: UUID) throws {
        for track in Track.allCases {
            let file = file(track, of: meeting)
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    private func levelsFile(of meeting: UUID) -> URL {
        folder(of: meeting).appending(path: "levels.json", directoryHint: .notDirectory)
    }

    func saveLevels(_ levels: MeetingLevels, of meeting: UUID) throws {
        try JSONEncoder().encode(levels).write(to: levelsFile(of: meeting), options: .atomic)
    }

    /// nil when they were never saved: the app crashed during the meeting.
    func levels(of meeting: UUID) -> MeetingLevels? {
        FileManager.default.contents(atPath: levelsFile(of: meeting).path)
            .flatMap { try? JSONDecoder().decode(MeetingLevels.self, from: $0) }
    }

    /// Deletes everything of one meeting. A meeting without audio is not an error.
    func delete(_ meeting: UUID) throws {
        let folder = folder(of: meeting)
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return
        }
        try FileManager.default.removeItem(at: folder)
    }
}
