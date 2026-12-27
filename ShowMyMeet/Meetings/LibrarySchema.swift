import Foundation
import SwiftData

/// The saved data. Until 0.1.0 ships version 1 may still change; after that only a new `VersionedSchema` with a
/// migration may change it.
enum LibrarySchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [ProjectRecord.self, RoutingRuleRecord.self, MeetingRecord.self, PhraseRecord.self]
    }

    @Model
    final class ProjectRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        /// Added after the first build. An added attribute needs a default, or older libraries do not open.
        var color: String = ProjectColor.gray.rawValue
        var createdAt: Date
        /// The project meetings go to when no rule names another. There is exactly one and it cannot be deleted.
        var isInbox: Bool
        @Relationship(deleteRule: .cascade, inverse: \RoutingRuleRecord.project) var rules: [RoutingRuleRecord] = []
        /// Nullify, never cascade: deleting a project must not delete recordings.
        @Relationship(deleteRule: .nullify, inverse: \MeetingRecord.project) var meetings: [MeetingRecord] = []

        init(id: UUID, name: String, color: ProjectColor, createdAt: Date, isInbox: Bool) {
            self.id = id
            self.name = name
            self.color = color.rawValue
            self.createdAt = createdAt
            self.isInbox = isInbox
        }
    }

    @Model
    final class RoutingRuleRecord {
        /// One rule per app.
        @Attribute(.unique) var bundleID: String
        /// Added after the first build.
        var appName: String = ""
        var startMode: String
        var project: ProjectRecord?

        init(app: SourceApp, startMode: StartMode, project: ProjectRecord) {
            self.bundleID = app.bundleID
            self.appName = app.name
            self.startMode = startMode.rawValue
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
        /// The app quit or crashed while this meeting was being recorded.
        var wasInterrupted: Bool
        /// The transcript is complete. Added after the first build.
        var isTranscribed: Bool = false
        @Relationship(deleteRule: .cascade, inverse: \PhraseRecord.meeting) var phrases: [PhraseRecord] = []
        var project: ProjectRecord?

        init(id: UUID, title: String, app: SourceApp, status: MeetingStatus, startedAt: Date, project: ProjectRecord) {
            self.id = id
            self.title = title
            self.sourceBundleID = app.bundleID
            self.sourceAppName = app.name
            self.status = status.rawValue
            self.startedAt = startedAt
            self.wasInterrupted = false
            self.project = project
        }
    }
}

extension LibrarySchemaV1 {
    @Model
    final class PhraseRecord {
        @Attribute(.unique) var id: UUID
        var track: String
        /// Seconds from the beginning of the meeting.
        var start: Double
        var end: Double
        var text: String
        var meeting: MeetingRecord?

        init(_ line: TranscriptLine, meeting: MeetingRecord) {
            id = line.id
            track = line.track.rawValue
            start = line.phrase.start
            end = line.phrase.end
            text = line.phrase.text
            self.meeting = meeting
        }
    }
}

typealias PhraseRecord = LibrarySchemaV1.PhraseRecord
typealias ProjectRecord = LibrarySchemaV1.ProjectRecord
typealias RoutingRuleRecord = LibrarySchemaV1.RoutingRuleRecord
typealias MeetingRecord = LibrarySchemaV1.MeetingRecord
