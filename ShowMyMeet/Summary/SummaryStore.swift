import Foundation
import SwiftData

/// Summaries and tasks of meetings.
extension LibraryStore {
    func summary(of meetingID: UUID) throws -> MeetingSummary? {
        try meeting(meetingID, in: modelContext).summary.map {
            try JSONDecoder().decode(MeetingSummary.self, from: $0)
        }
    }

    /// Of all meetings.
    func tasks() throws -> [MeetingTask] {
        try modelContext.fetch(FetchDescriptor<TaskRecord>(sortBy: [SortDescriptor(\.start)])).compactMap(\.value)
    }

    /// Meetings whose summary the last run did not get to, the oldest first.
    func meetingsAwaitingSummary() throws -> [UUID] {
        try modelContext.fetch(
            FetchDescriptor<MeetingRecord>(
                predicate: #Predicate { $0.awaitsSummary }, sortBy: [SortDescriptor(\.startedAt)])
        ).map(\.id)
    }

    func setAwaitsSummary(_ awaits: Bool, _ meetingID: UUID) throws {
        try write { context in
            try meeting(meetingID, in: context).awaitsSummary = awaits
        }
    }

    /// Replaces the summary and the tasks the owner has not touched. What the owner changed, closed or dismissed stays,
    /// and is not added a second time.
    func saveSummary(_ summary: MeetingSummary, tasks: [MeetingTask], of meetingID: UUID) throws {
        let data = try JSONEncoder().encode(summary)
        try write { context in
            let record = try meeting(meetingID, in: context)
            var kept: [String] = []
            for task in record.tasks {
                if task.isEdited || task.status != TaskStatus.open.rawValue {
                    kept += [task.title, task.foundAs]
                } else {
                    context.delete(task)
                }
            }
            for task in tasks where !kept.contains(where: { $0.isAlike(task.title) }) {
                context.insert(TaskRecord(task, speaker: speaker(of: task, in: record), meeting: record))
            }
            record.summary = data
            record.awaitsSummary = false
        }
    }

    /// Changes a task as the owner wants it.
    func changeTask(_ task: MeetingTask) throws {
        let title = try Self.checked(task.title)
        try write { context in
            let record = try taskRecord(task.id, in: context)
            record.title = title
            record.isMine = task.assignee == .me
            record.assignee = task.assignee.name
            record.speaker = record.meeting.flatMap { speaker(of: task, in: $0) }
            record.isAssigneeSure = task.isAssigneeSure
            record.dueText = task.dueText
            record.dueDate = task.dueDate
            record.isEdited = true
        }
    }

    func setStatus(_ status: TaskStatus, ofTask id: UUID) throws {
        try write { context in
            try taskRecord(id, in: context).status = status.rawValue
        }
    }

    private func speaker(of task: MeetingTask, in meeting: MeetingRecord) -> SpeakerRecord? {
        guard case .speaker(let id, _) = task.assignee else {
            return nil
        }
        return meeting.speakers.first { $0.id == id }
    }

    private func taskRecord(_ id: UUID, in context: ModelContext) throws -> TaskRecord {
        guard let record = try context.fetch(FetchDescriptor<TaskRecord>(predicate: #Predicate { $0.id == id })).first
        else {
            throw LibraryError.taskNotFound
        }
        return record
    }
}

extension TaskRecord {
    fileprivate var value: MeetingTask? {
        guard let meeting else {
            return nil
        }
        let who: Assignee =
            if isMine {
                .me
            } else if let speaker {
                .speaker(speaker.id, name: speaker.value.displayName)
            } else {
                assignee.isEmpty ? .nobody : .other(assignee)
            }
        return MeetingTask(
            id: id, meetingID: meeting.id, title: title, assignee: who, isAssigneeSure: isAssigneeSure,
            dueText: dueText, dueDate: dueDate, start: start, status: TaskStatus(rawValue: status) ?? .open,
            isEdited: isEdited)
    }
}
