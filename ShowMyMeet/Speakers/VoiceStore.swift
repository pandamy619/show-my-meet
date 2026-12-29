import Foundation
import SwiftData

/// What the projects know of voices.
extension LibraryStore {
    /// Gives a voice another name, in all meetings it was heard in. When the project knows a voice of that name, the
    /// two become one.
    func renameVoice(_ id: UUID, to name: String) throws {
        let name = try Self.checked(name)
        try write { context in
            guard
                let voice = try context.fetch(FetchDescriptor<VoiceRecord>(predicate: #Predicate { $0.id == id })).first
            else {
                return
            }
            let same = voice.project?.voices.first { $0 !== voice && !$0.isDeleted && $0.name.isSameName(as: name) }
            for speaker in Array(voice.speakers) {
                speaker.name = name
                speaker.voice = same ?? voice
            }
            voice.name = name
            if let same {
                same.join(voice)
                context.delete(voice)
            }
        }
    }

    /// Deletes a voice with all prints made of it. The names in past meetings stay.
    func deleteVoice(_ id: UUID) throws {
        try write { context in
            for voice in try context.fetch(FetchDescriptor<VoiceRecord>(predicate: #Predicate { $0.id == id })) {
                forget(voice, in: context)
            }
        }
        eraseDeleted()
    }

    /// Deletes every voice of a project, also the prints of speakers without a name.
    func deleteVoices(of projectID: UUID) throws {
        try write { context in
            let project = try project(projectID, in: context)
            for voice in project.voices {
                forget(voice, in: context)
            }
            for speaker in project.meetings.flatMap(\.speakers) {
                speaker.voicePrint = nil
                speaker.evidence = nil
            }
        }
        eraseDeleted()
    }

    /// A deleted voice must not stay in the file either. If that fails, it is gone from the library all the same.
    func eraseDeleted() {
        for configuration in modelContainer.configurations {
            do {
                try LibraryFile.eraseDeleted(at: configuration.url)
            } catch {
                AppLogger.library.error("Cannot erase deleted data: \(String(describing: error), privacy: .private)")
            }
        }
    }

    // MARK: Voices

    /// Makes a speaker's print part of the voice of the same name in a project, a new one if there is none.
    func learn(_ speaker: SpeakerRecord, for project: ProjectRecord, in context: ModelContext) {
        guard let print = speaker.voicePrint else {
            return
        }
        let name = speaker.name
        let known = project.voices.first {
            !$0.isDeleted && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        if let known, known === speaker.voice, !speaker.isRecognized {
            return
        }
        unlearn(speaker, in: context)
        let voice = known ?? VoiceRecord(name: name, project: project)
        if known == nil {
            context.insert(voice)
        }
        voice.add(print, seconds: speaker.seconds)
        voice.evidence = VoiceEvidence.joined(voice.evidenceValue, speaker.evidenceValue)?.data
        speaker.voice = voice
        speaker.isRecognized = false
    }

    /// Takes a speaker's print out of its voice. A voice made of nothing else is deleted.
    func unlearn(_ speaker: SpeakerRecord, in context: ModelContext, keepsVoice: Bool = false) {
        guard let voice = speaker.voice else {
            return
        }
        if !speaker.isRecognized, let print = speaker.voicePrint {
            voice.add(print, seconds: -speaker.seconds)
            if let evidence = speaker.evidenceValue {
                voice.evidence = voice.evidenceValue?.removing(evidence)?.data
            }
            if voice.seconds < 0.01, !keepsVoice {
                context.delete(voice)
            }
        }
        speaker.voice = nil
    }

    /// The print is what makes a voice recognizable, so it goes from the speakers too.
    func forget(_ voice: VoiceRecord, in context: ModelContext) {
        for speaker in voice.speakers {
            speaker.voicePrint = nil
            speaker.evidence = nil
        }
        context.delete(voice)
    }
}

extension VoiceRecord {
    /// Makes everything the other voice was made of part of this one.
    func join(_ other: VoiceRecord) {
        sum = Data(numbers: zip(sum.numbers(of: Float.self), other.sum.numbers(of: Float.self)).map { $0 + $1 })
        seconds += other.seconds
        evidence = VoiceEvidence.joined(evidenceValue, other.evidenceValue)?.data
    }

    func add(_ print: Data, seconds: Double) {
        let new = print.numbers(of: Float.self)
        let old = sum.isEmpty ? [Float](repeating: 0, count: new.count) : sum.numbers(of: Float.self)
        sum = Data(numbers: zip(old, new).map { $0 + $1 * Float(seconds) })
        self.seconds += seconds
    }

    var value: KnownVoice? {
        guard let project, let print = VoicePrint(data: sum) else {
            return nil
        }
        let meetings = Set(speakers.compactMap { $0.meeting?.id }).count
        return KnownVoice(
            id: id, projectID: project.id, name: name, print: print, evidence: evidenceValue, meetings: meetings)
    }

    var evidenceValue: VoiceEvidence? { evidence.flatMap(VoiceEvidence.init(data:)) }
}
