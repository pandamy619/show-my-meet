import Foundation
import SwiftData

/// Speakers of meetings and voices of projects.
extension LibraryStore {
    // MARK: Reading

    /// By number.
    func speakers(of meetingID: UUID) throws -> [Speaker] {
        try meeting(meetingID, in: modelContext).speakers.map(\.value).sorted { $0.number < $1.number }
    }

    /// The voices all projects know, by name.
    func voices() throws -> [KnownVoice] {
        try modelContext.fetch(FetchDescriptor<VoiceRecord>(sortBy: [SortDescriptor(\.name)])).compactMap(\.value)
    }

    /// Everyone the owner named, by project, the ones met last first. A name the app gave by the voice counts: that
    /// voice has a name because of the owner.
    func people() throws -> [UUID: [Person]] {
        let speakers = try modelContext.fetch(FetchDescriptor<SpeakerRecord>(predicate: #Predicate { $0.name != "" }))
        var found: [UUID: [Person]] = [:]
        for (project, speakers) in Dictionary(grouping: speakers, by: { $0.meeting?.project?.id }) {
            guard let project else {
                continue
            }
            let byName = Dictionary(grouping: speakers) { $0.name.lowercased() }.values
            found[project] = byName.compactMap { same in
                let meetings = Dictionary(same.compactMap(\.meeting).map { ($0.id, $0.startedAt) }) { first, _ in first
                }
                guard let last = same.max(by: { $0.metAt < $1.metAt }) else {
                    return nil
                }
                return Person(name: last.name, meetings: meetings.count, lastMet: last.metAt)
            }.sorted { ($1.lastMet, $0.name) < ($0.lastMet, $1.name) }
        }
        return found
    }

    /// Transcribed meetings whose speakers were not told apart, newest first.
    func meetingsWithoutSpeakers() throws -> [UUID] {
        let completed = MeetingStatus.completed.rawValue
        return try modelContext.fetch(
            FetchDescriptor<MeetingRecord>(
                predicate: #Predicate { $0.isTranscribed && !$0.hasSpeakers && $0.status == completed },
                sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        ).map(\.id)
    }

    /// Meetings a voice was heard in with the longest phrase of it in each, newest first.
    func samples(of voice: UUID) throws -> [VoiceSample] {
        let speakers =
            try modelContext.fetch(
                FetchDescriptor<VoiceRecord>(predicate: #Predicate { $0.id == voice })
            ).first?.speakers ?? []
        return speakers.compactMap { speaker in speaker.meeting.map { (speaker, $0) } }
            .sorted { $0.1.startedAt > $1.1.startedAt }
            .compactMap { speaker, meeting in
                VoiceSample(meeting: meeting.id, lines: speaker.phrases.compactMap(\.value))
            }
    }

    // MARK: Changes

    /// Keeps the names the owner gives while a meeting runs, so that they are there even if the app quits.
    func setGivenNames(_ names: [GivenName], of meetingID: UUID) throws {
        let data = try JSONEncoder().encode(names)
        try write { context in
            try meeting(meetingID, in: context).givenNames = data
        }
    }

    func givenNames(of meetingID: UUID) throws -> [GivenName] {
        try meeting(meetingID, in: modelContext).givenNames.map {
            try JSONDecoder().decode([GivenName].self, from: $0)
        } ?? []
    }

    /// Replaces what the app's track says by the same words with their speakers.
    /// - Parameter names: given by the owner while the meeting ran. The project learns these voices.
    func setSpeakers(_ labels: SpeakerLabels, of meetingID: UUID, names: [GivenName] = []) throws {
        var labels = labels
        let named = labels.apply(names)
        try write { context in
            let record = try meeting(meetingID, in: context)
            for speaker in record.speakers {
                context.delete(speaker)
            }
            for phrase in record.phrases where phrase.track == Track.app.rawValue {
                context.delete(phrase)
            }
            let speakers = try insert(labels, in: record, context)
            if let project = record.project {
                for speaker in labels.speakers where named.contains(speaker.id) {
                    // Quite another voice of the same name: the owner decides later whether it is the same person.
                    let known = project.voices.compactMap(\.value).first { $0.name.isSameName(as: speaker.name) }
                    if let added = speakers[speaker.id], known?.isUnlike(speaker) != true {
                        learn(added, for: project, in: context)
                    }
                }
            }
            record.givenNames = nil
            record.hasSpeakers = true
        }
    }

    /// - Returns: the new speakers by their id.
    @discardableResult
    func insert(
        _ labels: SpeakerLabels, in meeting: MeetingRecord, _ context: ModelContext
    ) throws -> [UUID: SpeakerRecord] {
        // A voice may have been deleted since it was recognized.
        let voices = try context.fetch(FetchDescriptor<VoiceRecord>())
        var speakers: [UUID: SpeakerRecord] = [:]
        for speaker in labels.speakers {
            let voice = voices.first { $0.id == speaker.voiceID }
            let added = SpeakerRecord(speaker, voice: voice, meeting: meeting)
            context.insert(added)
            speakers[speaker.id] = added
        }
        for line in labels.lines {
            var speaker: SpeakerRecord?
            if case .speaker(let id) = line.author {
                speaker = speakers[id]
            }
            context.insert(PhraseRecord(line, meeting: meeting, speaker: speaker))
        }
        return speakers
    }

    /// Names a speaker. The project learns the voice only when asked to, and never without a name.
    func nameSpeaker(_ id: UUID, _ name: String, remembersVoice: Bool) throws {
        let name = try Self.checked(name)
        try write { context in
            let speaker = try speaker(id, in: context)
            // Out of the voice it was part of before the name changes: that was someone else.
            if speaker.name != name || !remembersVoice {
                unlearn(speaker, in: context)
            }
            speaker.name = name
            if remembersVoice, let project = speaker.meeting?.project {
                learn(speaker, for: project, in: context)
            }
            speaker.isRecognized = false
        }
    }

    /// The name was a mistake, and so was what the project learned of the voice.
    func removeName(of id: UUID) throws {
        try write { context in
            let speaker = try speaker(id, in: context)
            unlearn(speaker, in: context)
            speaker.name = ""
            speaker.isRecognized = false
        }
    }

    /// Two speakers were one person. Everything of the first goes to the second.
    func mergeSpeaker(_ id: UUID, into target: UUID) throws {
        try write { context in
            var (from, into) = (try speaker(id, in: context), try speaker(target, in: context))
            guard from !== into else {
                return
            }
            // The one with a name stays.
            if into.name.isEmpty, !from.name.isEmpty {
                (from, into) = (into, from)
            }
            let project = into.voice != nil && !into.isRecognized ? into.voice?.project : nil
            if project != nil {
                unlearn(into, in: context, keepsVoice: true)
            }
            let prints = [from, into].compactMap { speaker in
                speaker.voicePrint.flatMap(VoicePrint.init(data:)).map { ($0, Float(speaker.seconds)) }
            }
            into.voicePrint = VoicePrint.average(prints)?.data ?? into.voicePrint
            into.evidence = VoiceEvidence.joined(into.evidenceValue, from.evidenceValue)?.data
            into.seconds += from.seconds
            for phrase in from.phrases {
                phrase.speaker = into
            }
            for task in from.tasks {
                task.speaker = into
            }
            if let project {
                learn(into, for: project, in: context)
            }
            unlearn(from, in: context)
            context.delete(from)
        }
    }

    /// Changes who said one line.
    func setAuthor(_ author: Author, of phraseID: UUID) throws {
        try write { context in
            let phrase = try phrase(phraseID, in: context)
            var speaker: SpeakerRecord?
            if case .speaker(let id) = author {
                speaker = try self.speaker(id, in: context)
            }
            move(phrase, to: speaker, isMine: author == .me, in: context)
        }
    }

    /// Gives one line to someone who was not among the speakers.
    func setNewAuthor(_ name: String, of phraseID: UUID) throws {
        let name = try Self.checked(name)
        try write { context in
            let phrase = try phrase(phraseID, in: context)
            guard let meeting = phrase.meeting else {
                throw LibraryError.meetingNotFound
            }
            let number = (meeting.speakers.map(\.number).max() ?? 0) + 1
            // Without a print: one line is too little to know a voice by.
            let speaker = SpeakerRecord(
                Speaker(id: UUID(), number: number, name: name), voice: nil, meeting: meeting)
            context.insert(speaker)
            move(phrase, to: speaker, isMine: false, in: context)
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

    // MARK: Lookup

    private func move(_ phrase: PhraseRecord, to speaker: SpeakerRecord?, isMine: Bool, in context: ModelContext) {
        let previous = phrase.speaker
        phrase.speaker = speaker
        phrase.isMine = isMine
        // A speaker without a line was a mistake, and so was the voice.
        if let previous, previous !== speaker, !previous.phrases.contains(where: { $0 !== phrase }) {
            unlearn(previous, in: context)
            context.delete(previous)
        }
    }

    private func speaker(_ id: UUID, in context: ModelContext) throws -> SpeakerRecord {
        guard
            let record = try context.fetch(FetchDescriptor<SpeakerRecord>(predicate: #Predicate { $0.id == id })).first
        else {
            throw LibraryError.speakerNotFound
        }
        return record
    }

    private func phrase(_ id: UUID, in context: ModelContext) throws -> PhraseRecord {
        guard
            let record = try context.fetch(FetchDescriptor<PhraseRecord>(predicate: #Predicate { $0.id == id })).first
        else {
            throw LibraryError.phraseNotFound
        }
        return record
    }
}

extension VoiceRecord {
    fileprivate func add(_ print: Data, seconds: Double) {
        let new = print.numbers(of: Float.self)
        let old = sum.isEmpty ? [Float](repeating: 0, count: new.count) : sum.numbers(of: Float.self)
        sum = Data(numbers: zip(old, new).map { $0 + $1 * Float(seconds) })
        self.seconds += seconds
    }

    fileprivate var value: KnownVoice? {
        guard let project, let print = VoicePrint(data: sum) else {
            return nil
        }
        let meetings = Set(speakers.compactMap { $0.meeting?.id }).count
        return KnownVoice(
            id: id, projectID: project.id, name: name, print: print, evidence: evidenceValue, meetings: meetings)
    }

    fileprivate var evidenceValue: VoiceEvidence? { evidence.flatMap(VoiceEvidence.init(data:)) }
}

extension SpeakerRecord {
    var value: Speaker {
        Speaker(
            id: id, number: number, name: name, isRecognized: isRecognized, voiceID: voice?.id,
            print: voicePrint.flatMap(VoicePrint.init(data:)), evidence: evidenceValue, seconds: seconds)
    }

    fileprivate var evidenceValue: VoiceEvidence? { evidence.flatMap(VoiceEvidence.init(data:)) }

    fileprivate var metAt: Date { meeting?.startedAt ?? .distantPast }
}
