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

    func delete(_ project: Project) async {
        await change { try await self.store.deleteProject(project.id, now: Date()) }
    }

    func setRule(_ app: SourceApp, project: UUID, startMode: StartMode) async {
        await change {
            try await self.store.setRule(bundleID: app.bundleID, projectID: project, startMode: startMode)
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

    /// Deletes the meeting and its audio.
    func delete(_ meeting: Meeting) async {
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

    private func fail(_ error: any Error) {
        AppLogger.library.error("Library: \(String(describing: error), privacy: .private)")
        hasFailed = true
    }
}
