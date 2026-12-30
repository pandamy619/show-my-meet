import Foundation
import Observation

/// What the windows show of the library, and the owner's changes to it.
@MainActor
@Observable
final class LibraryModel {
    private(set) var projects: [Project] = []
    private(set) var meetings: [Meeting] = []
    private(set) var rules: [RoutingRule] = []
    /// The last change could not be saved; the previous state is still there.
    var hasFailed = false
    /// How long sound is kept (`AppSettings.audioDays`).
    var audioDays: Int?
    /// Meetings whose sound a period would delete right now.
    @ObservationIgnored var expiredAudio: @MainActor (Int?) async -> Int = { _ in 0 }
    /// Meetings whose sound a limit of bytes by project would delete right now.
    @ObservationIgnored var excessAudio: @MainActor ([UUID: Int64]) async -> Int = { _ in 0 }
    /// Called once a limit was saved, to keep it.
    @ObservationIgnored var onAudioLimit: @MainActor () async -> Void = {}
    /// Waiting for the owner to confirm.
    var meetingToDelete: Meeting?
    /// Called before a meeting is deleted.
    @ObservationIgnored var onDelete: @MainActor (UUID) -> Void = { _ in }

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let files: RecordingFiles

    init(store: LibraryStore, files: RecordingFiles) {
        self.store = store
        self.files = files
    }

    var inboxID: UUID? { projects.first(where: \.isInbox)?.id }

    func meetings(in project: UUID) -> [Meeting] {
        meetings.filter { $0.projectID == project }
    }

    func rules(of project: UUID) -> [RoutingRule] {
        rules.filter { $0.projectID == project }
    }

    func reload() async {
        do {
            projects = try await store.projects()
            meetings = try await store.meetings()
            rules = try await store.rules()
        } catch {
            fail(error)
        }
    }

    func createProject(name: String) async {
        await change { _ = try await self.store.createProject(name: name, now: Date()) }
    }

    func rename(_ project: Project, to name: String) async {
        await change { try await self.store.renameProject(project.id, to: name) }
    }

    func setColor(_ color: ProjectColor, of project: Project) async {
        await change { try await self.store.setColor(color, of: project.id) }
    }

    /// Lets the sound of each of the projects take so many bytes, or any number.
    func setAudioLimit(_ limit: Int64?, of projects: Set<UUID>) async {
        await change {
            try await self.store.setAudioLimit(limit, of: projects)
            await self.onAudioLimit()
        }
    }

    func delete(_ project: Project) async {
        await change { try await self.store.deleteProject(project.id, now: Date()) }
    }

    func setRule(_ app: SourceApp, project: UUID, startMode: StartMode) async {
        await change {
            try await self.store.setRule(app, projectID: project, startMode: startMode)
        }
    }

    func deleteRule(_ rule: RoutingRule) async {
        await change { try await self.store.deleteRule(bundleID: rule.bundleID) }
    }

    func rename(_ meeting: Meeting, to title: String) async {
        await change { try await self.store.renameMeeting(meeting.id, to: title) }
    }

    func move(_ meeting: Meeting, to project: UUID) async {
        await change { try await self.store.moveMeeting(meeting.id, to: project) }
    }

    /// Bytes of audio by project.
    func audioSizes() async -> [UUID: Int64] {
        let (files, meetings) = (files, meetings)
        return await Task.detached {
            meetings.reduce(into: [:]) { sizes, meeting in
                if let project = meeting.projectID {
                    sizes[project, default: 0] += files.size(of: meeting.id)
                }
            }
        }.value
    }

    /// Deletes the audio of a project's finished meetings and keeps the meetings.
    func deleteAudio(of project: Project) async {
        let finished = meetings(in: project.id).filter { $0.status == .completed }.map(\.id)
        let files = files
        await change {
            try await Task.detached { try finished.forEach(files.deleteAudio) }.value
        }
    }

    func levels(of meeting: Meeting) async -> MeetingLevels? {
        let files = files
        return await Task.detached { files.levels(of: meeting.id) }.value
    }

    /// Deletes the meeting and its audio.
    func delete(_ meeting: Meeting) async {
        onDelete(meeting.id)
        await change {
            try await self.store.deleteMeeting(meeting.id)
            try self.files.delete(meeting.id)
        }
    }

    private func change(_ body: () async throws -> Void) async {
        do {
            try await body()
        } catch {
            fail(error)
        }
        await reload()
    }

    /// Tells the owner that a change was not saved.
    func fail(_ error: any Error) {
        AppLogger.library.error("Library: \(String(describing: error), privacy: .private)")
        hasFailed = true
    }
}
