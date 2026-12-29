import Foundation

/// Deletes the sound of meetings after as many days as the owner chose. The text, speakers and tasks stay.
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

    /// Meetings whose sound would be deleted now. One that has no complete text or speakers yet is not among them: the
    /// app still needs its sound.
    func expired(after days: Int?) async throws -> [UUID] {
        let now = now()
        let finished = try await store.meetingsWithSpeakers()
        return try await store.meetings().filter { meeting in
            meeting.status == .completed && finished.contains(meeting.id) && files.size(of: meeting.id) > 0
                && Self.end(of: meeting, days: days).map { $0 <= now } ?? false
        }.map(\.id)
    }

    func apply() async {
        do {
            let expired = try await expired(after: settings.audioDays)
            for meeting in expired {
                onDelete(meeting)
                try files.deleteAudio(of: meeting)
            }
            if !expired.isEmpty {
                AppLogger.library.notice("Deleted the sound of \(expired.count) meetings, as set")
            }
        } catch {
            AppLogger.library.error("Cannot delete old sound: \(String(describing: error), privacy: .private)")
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
