import Foundation
import SwiftData

/// The saved data. Until 0.1.0 ships version 1 may still change; after that only a new `VersionedSchema` with a
/// migration may change it.
enum LibrarySchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [
            ProjectRecord.self, RoutingRuleRecord.self, MeetingRecord.self, PhraseRecord.self,
            SpeakerRecord.self, VoiceRecord.self, TaskRecord.self,
        ]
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
        /// Bytes. Added after the first build.
        var audioLimit: Int64?
        @Relationship(deleteRule: .cascade, inverse: \RoutingRuleRecord.project) var rules: [RoutingRuleRecord] = []
        /// Nullify, never cascade: deleting a project must not delete recordings.
        @Relationship(deleteRule: .nullify, inverse: \MeetingRecord.project) var meetings: [MeetingRecord] = []
        /// Voices the project knows.
        @Relationship(deleteRule: .cascade, inverse: \VoiceRecord.project) var voices: [VoiceRecord] = []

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
        /// The speech model that made the transcript, empty for one from before this was noted.
        var speechModel: String = ""
        /// The speakers were told apart. Added after the first build.
        var hasSpeakers: Bool = false
        /// `[GivenName]` as JSON while the meeting runs, nil once its speakers have the names. Added after the
        /// first build.
        var givenNames: Data?
        /// `MeetingSummary` as JSON, nil until there is one. Added after the first build, as everything about tasks.
        var summary: Data?
        /// Where speakers were that the owner deleted: `Double`s, start and end of every line.
        var deletedTimes: Data = Data()
        /// The summary is to be made, now or after the next launch.
        var awaitsSummary: Bool = false
        @Relationship(deleteRule: .cascade, inverse: \TaskRecord.meeting) var tasks: [TaskRecord] = []
        @Relationship(deleteRule: .cascade, inverse: \PhraseRecord.meeting) var phrases: [PhraseRecord] = []
        @Relationship(deleteRule: .cascade, inverse: \SpeakerRecord.meeting) var speakers: [SpeakerRecord] = []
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
        /// Start and end of every word: `Double`s, two for each. Added after the first build, as everything below.
        var wordTimes: Data = Data()
        /// The owner said it, though it came from the app's track.
        var isMine: Bool = false
        /// nil for the owner, and for someone not known.
        var speaker: SpeakerRecord?
        var meeting: MeetingRecord?

        init(_ line: TranscriptLine, meeting: MeetingRecord, speaker: SpeakerRecord? = nil) {
            id = line.id
            track = line.track.rawValue
            start = line.phrase.start
            end = line.phrase.end
            text = line.phrase.text
            wordTimes = Data(numbers: line.phrase.words.flatMap { [$0.start, $0.end] })
            isMine = line.track == .app && line.author == .me
            self.speaker = speaker
            self.meeting = meeting
        }
    }

    /// Someone on the other side of one meeting.
    @Model
    final class SpeakerRecord {
        @Attribute(.unique) var id: UUID
        /// By who spoke first, from 1: the name until there is a real one.
        var number: Int
        var name: String
        /// The app gave the name by the voice; the owner has not confirmed it.
        var isRecognized: Bool
        /// `VoicePrint.data`. nil once the owner deleted the voice.
        var voicePrint: Data?
        /// `VoiceEvidence.data`, deleted together with the print. Added after the first build.
        var evidence: Data?
        /// Seconds of speech, the weight of the print.
        var seconds: Double
        /// The project's voice this one belongs to.
        var voice: VoiceRecord?
        var meeting: MeetingRecord?
        @Relationship(deleteRule: .nullify, inverse: \PhraseRecord.speaker) var phrases: [PhraseRecord] = []
        @Relationship(deleteRule: .nullify, inverse: \TaskRecord.speaker) var tasks: [TaskRecord] = []

        init(_ speaker: Speaker, voice: VoiceRecord?, meeting: MeetingRecord) {
            id = speaker.id
            number = speaker.number
            name = speaker.name
            isRecognized = speaker.isRecognized
            voicePrint = speaker.print?.data
            evidence = speaker.evidence?.data
            seconds = speaker.seconds
            self.voice = voice
            self.meeting = meeting
        }
    }

    /// A voice a project knows by name. Made only of speakers the owner named.
    @Model
    final class VoiceRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        /// The sum of the prints it was made of, each times its seconds, so a print can be taken out again.
        var sum: Data
        var seconds: Double
        /// The evidence of the same speakers, added up. Added after the first build.
        var evidence: Data?
        var project: ProjectRecord?
        @Relationship(deleteRule: .nullify, inverse: \SpeakerRecord.voice) var speakers: [SpeakerRecord] = []

        init(name: String, project: ProjectRecord) {
            id = UUID()
            self.name = name
            sum = Data()
            seconds = 0
            self.project = project
        }
    }
}

extension LibrarySchemaV1 {
    /// Something to do after a meeting.
    @Model
    final class TaskRecord {
        @Attribute(.unique) var id: UUID
        var title: String
        /// The title the model gave it: a new summary finds the same work again even if the owner put it otherwise.
        var foundAs: String
        var isMine: Bool
        /// The name of whoever does it, also of a speaker, should they go. Empty for the owner and for nobody.
        var assignee: String
        /// Whether whoever it is said so themselves.
        var isAssigneeSure: Bool
        /// As it was said.
        var dueText: String?
        var dueDate: Date?
        /// Where in the meeting it was said, in seconds.
        var start: Double
        var status: String
        /// The owner changed it, so a new summary leaves it alone.
        var isEdited: Bool
        var speaker: SpeakerRecord?
        var meeting: MeetingRecord?

        init(_ task: MeetingTask, speaker: SpeakerRecord?, meeting: MeetingRecord) {
            id = task.id
            title = task.title
            foundAs = task.title
            isMine = task.assignee == .me
            assignee = task.assignee.name
            isAssigneeSure = task.isAssigneeSure
            dueText = task.dueText
            dueDate = task.dueDate
            start = task.start
            status = task.status.rawValue
            isEdited = task.isEdited
            self.speaker = speaker
            self.meeting = meeting
        }
    }
}

typealias TaskRecord = LibrarySchemaV1.TaskRecord
typealias SpeakerRecord = LibrarySchemaV1.SpeakerRecord
typealias VoiceRecord = LibrarySchemaV1.VoiceRecord
typealias PhraseRecord = LibrarySchemaV1.PhraseRecord
typealias ProjectRecord = LibrarySchemaV1.ProjectRecord
typealias RoutingRuleRecord = LibrarySchemaV1.RoutingRuleRecord
typealias MeetingRecord = LibrarySchemaV1.MeetingRecord
