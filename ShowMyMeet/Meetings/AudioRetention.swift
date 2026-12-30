import Foundation

/// Deletes the sound of meetings after as many days as the owner chose, and the oldest of a project that takes more
/// than its limit. The text, speakers and tasks stay.
@MainActor
final class AudioRetention {
    private let store: LibraryStore
    private let files: RecordingFiles
    private let settings: AppSettings
    private let now: () -> Date
    /// Called before the sound of a meeting goes.
    var onDelete: @MainActor (UUID) -> Void = { _ in }

    init(store: LibraryStore, files: RecordingFiles, settings: AppSettings, now: @escaping () -> Date = { Date() }) {
        self.store = store
        self.files = files
        self.settings = settings
        self.now = now
    }

    /// The day the sound of a meeting goes.
    static func end(of meeting: Meeting, days: Int?) -> Date? {
        days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: meeting.endedAt ?? meeting.startedAt) }
    }

    /// Meetings whose sound would be deleted now because of its age.
    func expired(after days: Int?) async throws -> [UUID] {
        let now = now()
        return try await deletable().filter { meeting in
            Self.end(of: meeting, days: days).map { $0 <= now } ?? false
        }.map(\.id)
    }

    /// Meetings whose sound would be deleted now for its project to keep the limit, the oldest first.
    /// - Parameter limits: bytes by project.
    func excess(over limits: [UUID: Int64]) async throws -> [UUID] {
        let (deletable, meetings) = (try await deletable(), try await store.meetings())
        var excess: [UUID] = []
        for (project, limit) in limits {
            // What cannot be deleted yet takes its place too.
            var size = meetings.filter { $0.projectID == project }.reduce(0) { $0 + files.size(of: $1.id) }
            for meeting in deletable.reversed() where meeting.projectID == project && size > limit {
                excess.append(meeting.id)
                size -= files.size(of: meeting.id)
            }
        }
        return excess
    }

    /// Meetings with sound, newest first. One that has no complete text or speakers yet is not among them: the app
    /// still needs its sound.
    private func deletable() async throws -> [Meeting] {
        let finished = try await store.meetingsWithSpeakers()
        return try await store.meetings().filter { meeting in
            meeting.status == .completed && finished.contains(meeting.id) && files.size(of: meeting.id) > 0
        }
    }

    func apply() async {
        do {
            try delete(try await expired(after: settings.audioDays))
            let limits = try await store.projects().compactMap { project in
                project.audioLimit.map { (project.id, $0) }
            }
            if !limits.isEmpty {
                try delete(try await excess(over: Dictionary(uniqueKeysWithValues: limits)))
            }
        } catch {
            AppLogger.library.error("Cannot delete old sound: \(String(describing: error), privacy: .private)")
        }
    }

    private func delete(_ meetings: [UUID]) throws {
        for meeting in meetings {
            onDelete(meeting)
            try files.deleteAudio(of: meeting)
        }
        if !meetings.isEmpty {
            AppLogger.library.notice("Deleted the sound of \(meetings.count) meetings, as set")
        }
    }

    /// Looks every hour, as the app may run for weeks.
    func run() async {
        while !Task.isCancelled {
            await apply()
            try? await Task.sleep(for: .seconds(3600))
        }
    }
}
