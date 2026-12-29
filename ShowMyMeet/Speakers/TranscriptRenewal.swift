import Foundation
import SwiftData

/// A transcript made again by another speech model.
struct RenewedTranscript: Sendable {
    /// Of the microphone's track.
    let own: [TranscriptLine]
    /// Of the app's track.
    let others: SpeakerLabels
    let hasSpeakers: Bool
}

extension LibraryStore {
    /// Complete transcripts another model made, oldest first: a voice named there is recognized in the later ones.
    func meetingsTranscribed(without model: String) throws -> [UUID] {
        let completed = MeetingStatus.completed.rawValue
        return try modelContext.fetch(
            FetchDescriptor<MeetingRecord>(
                predicate: #Predicate {
                    $0.isTranscribed && $0.speechModel != model && $0.status == completed
                },
                sortBy: [SortDescriptor(\.startedAt)])
        ).map(\.id)
    }

    /// Replaces a transcript at once and keeps the names and lines the owner corrected.
    func renewTranscript(of meetingID: UUID, with renewed: RenewedTranscript, model: String) throws {
        try write { context in
            let record = try meeting(meetingID, in: context)
            record.speechModel = model
            // Better the old text than none.
            guard record.phrases.isEmpty || !renewed.own.isEmpty || !renewed.others.lines.isEmpty else {
                return
            }
            var labels = renewed.others
            var corrections = OwnerCorrections(
                lines: record.phrases.compactMap(\.value), speakers: record.speakers.map(\.value))
            corrections.apply(to: &labels)
            let deleted = record.deletedTimes.numbers(of: Double.self)
            labels.removeLines(
                at: stride(from: 0, to: deleted.count - 1, by: 2).map { deleted[$0]...deleted[$0 + 1] })

            var learned: Set<UUID> = []
            var tasks: [UUID: [TaskRecord]] = [:]
            for speaker in record.speakers {
                // Its print makes way for the new one in the project's voice. Without a successor the voice stays.
                let successor = labels.speakers.first { corrections.successors[$0.id] == speaker.id }
                if speaker.voice != nil, !speaker.isRecognized, let successor, successor.print != nil {
                    learned.insert(successor.id)
                    unlearn(speaker, in: context, keepsVoice: true)
                }
                for task in speaker.tasks {
                    task.assignee = speaker.value.displayName
                    if let successor {
                        tasks[successor.id, default: []].append(task)
                    }
                }
                context.delete(speaker)
            }
            for phrase in record.phrases {
                context.delete(phrase)
            }
            let speakers = try insert(labels, in: record, context)
            for line in renewed.own {
                context.insert(PhraseRecord(line, meeting: record))
            }
            for (id, tasks) in tasks {
                tasks.forEach { $0.speaker = speakers[id] }
            }
            for id in learned {
                if let speaker = speakers[id], let project = record.project {
                    learn(speaker, for: project, in: context)
                }
            }
            record.hasSpeakers = renewed.hasSpeakers
        }
    }
}
