import Foundation
import SwiftData
import Testing

@testable import ShowMyMeet

/// Libraries written by earlier builds must open with everything in them.
struct OlderLibraryTests {
    @Test func theFirstBuildsLibraryOpens() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "older-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "a.store")
        let (work, meeting) = (UUID(), UUID())
        try FirstBuild.write(to: url, project: work, meeting: meeting)

        let store = LibraryStore(modelContainer: try LibraryStore.makeContainer(at: url))
        #expect(try await store.projects().map(\.name) == ["Inbox", "Work"])
        #expect(try await store.meetings().map(\.id) == [meeting])
        #expect(try await store.meetings().first?.projectID == work)
        #expect(try await store.rules().map(\.appName) == ["ru.keepcoder.Telegram"])
        // And it can be changed and read again.
        try await store.setColor(.green, of: work)
        let again = LibraryStore(modelContainer: try LibraryStore.makeContainer(at: url))
        #expect(try await again.projects().last?.color == .green)
    }

    @Test func theLibraryFromBeforeSpeakersOpens() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "older-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "a.store")
        let meeting = UUID()
        try BuildWithTranscripts.write(to: url, meeting: meeting)

        let store = LibraryStore(modelContainer: try LibraryStore.makeContainer(at: url))
        #expect(try await store.phrases(of: meeting).map(\.phrase.text) == ["Добрый день", "Привет"])
        #expect(try await store.phrases(of: meeting).map(\.author) == [.others, .me])
        #expect(try await store.speakers(of: meeting).isEmpty)
        // Its speakers are told apart at the next launch, and can be named.
        #expect(try await store.meetingsWithoutSpeakers() == [meeting])
        let lines = try await store.phrases(of: meeting).filter { $0.track == .app }
        try await store.setSpeakers(SpeakerLabels(lines, heard: .turns([[1, 0]], at: lines), known: []), of: meeting)
        let speaker = try #require(try await store.speakers(of: meeting).first)
        try await store.nameSpeaker(speaker.id, "Олег", remembersVoice: true)
        let again = LibraryStore(modelContainer: try LibraryStore.makeContainer(at: url))
        #expect(try await again.voices().map(\.name) == ["Олег"])
    }
}

/// The schema of commit f755574, before meetings had speakers.
private enum BuildWithTranscripts: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [ProjectRecord.self, RoutingRuleRecord.self, MeetingRecord.self, PhraseRecord.self]
    }

    static func write(to url: URL, meeting: UUID) throws {
        let schema = Schema(versionedSchema: Self.self)
        let container = try ModelContainer(
            for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let inbox = ProjectRecord()
        context.insert(inbox)
        let record = MeetingRecord(id: meeting, project: inbox)
        context.insert(record)
        context.insert(PhraseRecord(track: "app", start: 0, text: "Добрый день", meeting: record))
        context.insert(PhraseRecord(track: "microphone", start: 2, text: "Привет", meeting: record))
        try context.save()
    }

    @Model
    final class ProjectRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var color: String = "gray"
        var createdAt: Date
        var isInbox: Bool
        @Relationship(deleteRule: .cascade, inverse: \RoutingRuleRecord.project) var rules: [RoutingRuleRecord] = []
        @Relationship(deleteRule: .nullify, inverse: \MeetingRecord.project) var meetings: [MeetingRecord] = []

        init() {
            id = UUID()
            name = "Inbox"
            createdAt = .start
            isInbox = true
        }
    }

    @Model
    final class RoutingRuleRecord {
        @Attribute(.unique) var bundleID: String
        var appName: String = ""
        var startMode: String
        var project: ProjectRecord?

        init(bundleID: String) {
            self.bundleID = bundleID
            startMode = "ask"
        }
    }

    @Model
    final class MeetingRecord {
        @Attribute(.unique) var id: UUID
        var title = "Call"
        var sourceBundleID = "ru.keepcoder.Telegram"
        var sourceAppName = "Telegram"
        var status = "completed"
        var startedAt: Date
        var endedAt: Date?
        var wasInterrupted = false
        var isTranscribed: Bool = true
        @Relationship(deleteRule: .cascade, inverse: \PhraseRecord.meeting) var phrases: [PhraseRecord] = []
        var project: ProjectRecord?

        init(id: UUID, project: ProjectRecord) {
            self.id = id
            startedAt = .start
            self.project = project
        }
    }

    @Model
    final class PhraseRecord {
        @Attribute(.unique) var id: UUID
        var track: String
        var start: Double
        var end: Double
        var text: String
        var meeting: MeetingRecord?

        init(track: String, start: Double, text: String, meeting: MeetingRecord) {
            id = UUID()
            self.track = track
            self.start = start
            end = start + 1
            self.text = text
            self.meeting = meeting
        }
    }
}

/// The schema of the build of 2026-12-27, 12:02, before projects had colours and rules had app names.
private enum FirstBuild: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [ProjectRecord.self, RoutingRuleRecord.self, MeetingRecord.self] }

    static func write(to url: URL, project: UUID, meeting: UUID) throws {
        let schema = Schema(versionedSchema: Self.self)
        let container = try ModelContainer(
            for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
        let context = ModelContext(container)
        context.insert(ProjectRecord(id: UUID(), name: "Inbox", createdAt: .start, isInbox: true))
        let work = ProjectRecord(id: project, name: "Work", createdAt: .start, isInbox: false)
        context.insert(work)
        context.insert(RoutingRuleRecord(bundleID: "ru.keepcoder.Telegram", startMode: "automatic", project: work))
        context.insert(MeetingRecord(id: meeting, project: work))
        try context.save()
    }

    @Model
    final class ProjectRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var createdAt: Date
        var isInbox: Bool
        @Relationship(deleteRule: .cascade, inverse: \RoutingRuleRecord.project) var rules: [RoutingRuleRecord] = []
        @Relationship(deleteRule: .nullify, inverse: \MeetingRecord.project) var meetings: [MeetingRecord] = []

        init(id: UUID, name: String, createdAt: Date, isInbox: Bool) {
            self.id = id
            self.name = name
            self.createdAt = createdAt
            self.isInbox = isInbox
        }
    }

    @Model
    final class RoutingRuleRecord {
        @Attribute(.unique) var bundleID: String
        var startMode: String
        var project: ProjectRecord?

        init(bundleID: String, startMode: String, project: ProjectRecord) {
            self.bundleID = bundleID
            self.startMode = startMode
            self.project = project
        }
    }

    @Model
    final class MeetingRecord {
        @Attribute(.unique) var id: UUID
        var title: String
        var sourceBundleID: String
        var sourceAppName: String
        var status: String
        var startedAt: Date
        var endedAt: Date?
        var wasInterrupted: Bool
        var project: ProjectRecord?

        init(id: UUID, project: ProjectRecord) {
            self.id = id
            title = "Call"
            sourceBundleID = "ru.keepcoder.Telegram"
            sourceAppName = "Telegram"
            status = "completed"
            startedAt = .start
            wasInterrupted = false
            self.project = project
        }
    }
}
