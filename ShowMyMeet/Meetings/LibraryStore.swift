import Foundation
import SwiftData

enum LibraryError: Error, Equatable {
    case projectNotFound
    case meetingNotFound
    case inboxCannotChange
    case speakerNotFound
    case phraseNotFound
    case taskNotFound
    case emptyName
}

/// Projects, routing rules and meetings on disk. Every change is one transaction (`write`): it is saved whole or the
/// previous state stays.
@ModelActor
actor LibraryStore {
    static func makeContainer(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: LibrarySchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    /// Runs a change and saves it. If the change or the save fails, nothing of it stays in memory or on disk.
    @discardableResult
    func write<Value: Sendable>(_ change: (ModelContext) throws -> Value) throws -> Value {
        modelContext.autosaveEnabled = false
        do {
            let value = try change(modelContext)
            try modelContext.save()
            return value
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    // MARK: Projects

    /// The inbox first, then the others by name.
    func projects() throws -> [Project] {
        try modelContext.fetch(FetchDescriptor<ProjectRecord>()).map(\.value).sorted {
            ($0.isInbox ? 0 : 1, $0.name.lowercased()) < ($1.isInbox ? 0 : 1, $1.name.lowercased())
        }
    }

    /// The inbox, created on the first launch.
    @discardableResult
    func inbox(now: Date) throws -> Project {
        try write { context in
            try inboxRecord(in: context, now: now).value
        }
    }

    func createProject(name: String, now: Date) throws -> Project {
        let name = try Self.checked(name)
        return try write { context in
            // The colour used least so far, so new projects differ.
            let used = try context.fetch(FetchDescriptor<ProjectRecord>(predicate: #Predicate { !$0.isInbox }))
                .map(\.color)
            let counts = ProjectColor.allCases.map { color in used.count { $0 == color.rawValue } }
            let color = zip(ProjectColor.allCases, counts).min { $0.1 < $1.1 }?.0 ?? .violet
            let record = ProjectRecord(id: UUID(), name: name, color: color, createdAt: now, isInbox: false)
            context.insert(record)
            return record.value
        }
    }

    func renameProject(_ id: UUID, to name: String) throws {
        let name = try Self.checked(name)
        try write { context in
            let record = try project(id, in: context)
            guard !record.isInbox else {
                throw LibraryError.inboxCannotChange
            }
            record.name = name
        }
    }

    func setColor(_ color: ProjectColor, of id: UUID) throws {
        try write { context in
            try project(id, in: context).color = color.rawValue
        }
    }

    /// - Parameter limit: bytes of sound for each of the projects, nil for no limit.
    func setAudioLimit(_ limit: Int64?, of projects: Set<UUID>) throws {
        try write { context in
            for id in projects {
                try project(id, in: context).audioLimit = limit
            }
        }
    }

    /// Deletes the project and its rules. Its meetings move to the inbox: recordings go only when asked for.
    func deleteProject(_ id: UUID, now: Date) throws {
        try write { context in
            let record = try project(id, in: context)
            guard !record.isInbox else {
                throw LibraryError.inboxCannotChange
            }
            let inbox = try inboxRecord(in: context, now: now)
            for voice in record.voices {
                forget(voice, in: context)
            }
            for meeting in record.meetings {
                meeting.project = inbox
            }
            context.delete(record)
        }
        eraseDeleted()
    }

    // MARK: Rules

    func rules() throws -> [RoutingRule] {
        try modelContext.fetch(FetchDescriptor<RoutingRuleRecord>(sortBy: [SortDescriptor(\.appName)]))
            .compactMap(\.value)
    }

    func setRule(_ app: SourceApp, projectID: UUID, startMode: StartMode) throws {
        try write { context in
            let project = try project(projectID, in: context)
            if let existing = try rule(app.bundleID, in: context) {
                existing.appName = app.name
                existing.project = project
                existing.startMode = startMode.rawValue
            } else {
                context.insert(RoutingRuleRecord(app: app, startMode: startMode, project: project))
            }
        }
    }

    func deleteRule(bundleID: String) throws {
        try write { context in
            if let existing = try rule(bundleID, in: context) {
                context.delete(existing)
            }
        }
    }

    // MARK: Meetings

    /// Newest first.
    func meetings() throws -> [Meeting] {
        try modelContext.fetch(FetchDescriptor<MeetingRecord>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
            .map(\.value)
    }

    /// Adds a draft before its first sound is written, so a recording on disk always has its row.
    func addDraft(_ id: UUID, app: SourceApp, title: String, projectID: UUID?, now: Date) throws {
        try write { context in
            // The project may have been deleted since the rule was read: the meeting still has to be recorded.
            let named = try projectID.flatMap { try projectRecord($0, in: context) }
            let project = try named ?? inboxRecord(in: context, now: now)
            context.insert(
                MeetingRecord(id: id, title: title, app: app, status: .draft, startedAt: now, project: project))
        }
    }

    func setStatus(_ status: MeetingStatus, of id: UUID, endedAt: Date? = nil) throws {
        try write { context in
            let record = try meeting(id, in: context)
            record.status = status.rawValue
            if let endedAt {
                record.endedAt = endedAt
            }
        }
    }

    func renameMeeting(_ id: UUID, to title: String) throws {
        let title = try Self.checked(title)
        try write { context in
            try meeting(id, in: context).title = title
        }
    }

    func moveMeeting(_ id: UUID, to projectID: UUID) throws {
        try write { context in
            let (meeting, project) = (try meeting(id, in: context), try project(projectID, in: context))
            // The voices the owner named here go along, so the new project knows them.
            for speaker in meeting.speakers where speaker.voice != nil && !speaker.isRecognized {
                learn(speaker, for: project, in: context)
            }
            meeting.project = project
        }
    }

    /// Deletes the row. The caller deletes the audio afterwards (`RecordingFiles.delete`).
    func deleteMeeting(_ id: UUID) throws {
        try write { context in
            context.delete(try meeting(id, in: context))
        }
    }

    /// Meetings the last run left unfinished. They are kept and marked: what was recorded may be all there is.
    @discardableResult
    func closeInterrupted() throws -> Int {
        try write { context in
            let unfinished = [MeetingStatus.draft.rawValue, MeetingStatus.recording.rawValue]
            let found = try context.fetch(
                FetchDescriptor<MeetingRecord>(predicate: #Predicate { unfinished.contains($0.status) }))
            for record in found {
                record.status = MeetingStatus.completed.rawValue
                record.wasInterrupted = true
            }
            return found.count
        }
    }

    // MARK: Transcripts

    /// In the order they were said.
    func phrases(of meeting: UUID) throws -> [TranscriptLine] {
        let descriptor = FetchDescriptor<PhraseRecord>(
            predicate: #Predicate { $0.meeting?.id == meeting },
            // Two people may begin at once: their order must not change from one look to the next.
            sortBy: [SortDescriptor(\.start), SortDescriptor(\.track)])
        return try modelContext.fetch(descriptor).compactMap(\.value)
    }

    func addPhrases(_ lines: [TranscriptLine], to meetingID: UUID) throws {
        try write { context in
            let record = try meeting(meetingID, in: context)
            for line in lines {
                context.insert(PhraseRecord(line, meeting: record))
            }
        }
    }

    /// Before a meeting is transcribed from the start.
    func deletePhrases(of meetingID: UUID) throws {
        try write { context in
            for phrase in try meeting(meetingID, in: context).phrases {
                context.delete(phrase)
            }
        }
    }

    /// - Parameter model: the speech model that made the transcript.
    func setTranscribed(_ id: UUID, by model: String) throws {
        try write { context in
            let record = try meeting(id, in: context)
            record.isTranscribed = true
            record.speechModel = model
        }
    }

    /// Meetings that are over but have no complete transcript, newest first.
    func untranscribedMeetings() throws -> [UUID] {
        let completed = MeetingStatus.completed.rawValue
        return try modelContext.fetch(
            FetchDescriptor<MeetingRecord>(
                predicate: #Predicate { !$0.isTranscribed && $0.status == completed },
                sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        ).map(\.id)
    }

    // MARK: Lookup

    static func checked(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw LibraryError.emptyName
        }
        return name
    }

    private func inboxRecord(in context: ModelContext, now: Date) throws -> ProjectRecord {
        if let record = try context.fetch(FetchDescriptor<ProjectRecord>(predicate: #Predicate { $0.isInbox })).first {
            return record
        }
        // The name on screen comes from the interface language (`Project.displayName`), not from here.
        let record = ProjectRecord(id: UUID(), name: "Inbox", color: .gray, createdAt: now, isInbox: true)
        context.insert(record)
        return record
    }

    private func projectRecord(_ id: UUID, in context: ModelContext) throws -> ProjectRecord? {
        try context.fetch(FetchDescriptor<ProjectRecord>(predicate: #Predicate { $0.id == id })).first
    }

    func project(_ id: UUID, in context: ModelContext) throws -> ProjectRecord {
        guard let record = try projectRecord(id, in: context) else {
            throw LibraryError.projectNotFound
        }
        return record
    }

    private func rule(_ bundleID: String, in context: ModelContext) throws -> RoutingRuleRecord? {
        try context.fetch(FetchDescriptor<RoutingRuleRecord>(predicate: #Predicate { $0.bundleID == bundleID })).first
    }

    func meeting(_ id: UUID, in context: ModelContext) throws -> MeetingRecord {
        guard
            let record = try context.fetch(FetchDescriptor<MeetingRecord>(predicate: #Predicate { $0.id == id })).first
        else {
            throw LibraryError.meetingNotFound
        }
        return record
    }
}

extension ProjectRecord {
    fileprivate var value: Project {
        Project(
            id: id, name: name, color: ProjectColor(rawValue: color) ?? .gray, isInbox: isInbox, audioLimit: audioLimit)
    }
}

extension RoutingRuleRecord {
    /// nil when it names no project or a start mode of a newer version: the app then counts as unknown and asks.
    fileprivate var value: RoutingRule? {
        guard let project, let mode = StartMode(rawValue: startMode) else {
            return nil
        }
        return RoutingRule(
            bundleID: bundleID, appName: appName.isEmpty ? bundleID : appName, projectID: project.id, startMode: mode)
    }
}

extension PhraseRecord {
    var value: TranscriptLine? {
        Track(rawValue: track).map { track in
            var phrase = TranscriptPhrase(start: start, end: end, text: text)
            let (texts, times) = (text.split(separator: " "), wordTimes.numbers(of: Double.self))
            if times.count == texts.count * 2 {
                phrase.words = texts.enumerated().map { index, text in
                    RecognizedWord(text: String(text), start: times[2 * index], end: times[2 * index + 1])
                }
            }
            let author: Author? = speaker.map { .speaker($0.id) } ?? (isMine ? .me : nil)
            return TranscriptLine(id: id, track: track, phrase: phrase, author: author)
        }
    }
}

extension MeetingRecord {
    fileprivate var value: Meeting {
        Meeting(
            id: id, projectID: project?.id, title: title, app: SourceApp(bundleID: sourceBundleID, name: sourceAppName),
            status: MeetingStatus(rawValue: status) ?? .completed, startedAt: startedAt, endedAt: endedAt,
            wasInterrupted: wasInterrupted)
    }
}
