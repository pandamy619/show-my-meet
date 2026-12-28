import Foundation
import Observation

/// Tells the speakers of meetings apart while they run and settles it after they end. Keeps what the windows show of
/// speakers and voices, and makes the owner's changes to them.
@MainActor
@Observable
final class SpeakerCenter: TranscriptObserver {
    /// Speakers of the meetings that were opened. None while a meeting runs.
    private(set) var speakers: [UUID: [Speaker]] = [:]
    /// The voices all projects know.
    private(set) var voices: [KnownVoice] = []
    /// Everyone the owner named, by project, the ones met last first.
    private(set) var people: [UUID: [Person]] = [:]
    /// Meetings that ended and are being divided among speakers.
    private(set) var running: Set<UUID> = []
    private(set) var failed: Set<UUID> = []

    /// Running meetings. Numbers may still change from one look to the next.
    private var live: [UUID: Preliminary] = [:]

    @ObservationIgnored private let model: (any VoiceAnalyzing)?
    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let files: RecordingFiles
    @ObservationIgnored private let transcripts: TranscriptionCenter
    @ObservationIgnored private let wait: @Sendable () async throws -> Void
    @ObservationIgnored private var followers: [UUID: Follower] = [:]
    /// Called when a change of the owner could not be saved.
    @ObservationIgnored var onFailure: @MainActor (any Error) -> Void = { _ in }

    private struct Preliminary {
        let heard: Diarization
        let names: [Int: String]
    }

    private struct Follower {
        let voices: TrackVoices
        let task: Task<Void, Never>
    }

    /// - Parameter model: nil when the app was built without the voice models.
    init(
        model: (any VoiceAnalyzing)?, store: LibraryStore, files: RecordingFiles, transcripts: TranscriptionCenter,
        wait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(5)) }
    ) {
        self.model = model
        self.store = store
        self.files = files
        self.transcripts = transcripts
        self.wait = wait
        transcripts.observer = self
    }

    // MARK: Showing

    /// The name to show for whoever said a line of the app's track, nil when nobody knows.
    func name(of line: TranscriptLine, in meeting: UUID) -> String? {
        switch line.author {
        case .me:
            return nil
        case .speaker(let id):
            return speakers[meeting]?.first { $0.id == id }?.displayName
        case .others:
            guard let live = live[meeting],
                let voice = live.heard.speaker(from: line.phrase.start, to: line.phrase.end)
            else {
                return nil
            }
            return live.names[voice] ?? String(localized: "Speaker \(voice + 1)")
        }
    }

    func voices(of project: UUID?) -> [KnownVoice] {
        voices.filter { $0.projectID == project }
    }

    /// Whom a speaker without a name sounds like: a named speaker of the meeting or a voice of its project. Only a
    /// suggestion, the owner decides.
    func suggestion(for speaker: Speaker, in meeting: UUID, project: UUID?) -> String? {
        speaker.name.isEmpty ? soundsLike(speaker, in: meeting, project: project).first : nil
    }

    /// The people of the project to choose a name from: first whom the speaker sounds like, then the ones met last.
    func candidates(for speaker: Speaker, in meeting: UUID, project: UUID?) -> [Candidate] {
        let alike = soundsLike(speaker, in: meeting, project: project)
        let known = project.flatMap { people[$0] } ?? []
        let others = known.map(\.name).filter { name in !alike.contains { $0.isSameName(as: name) } }
        return (alike + others).filter { !$0.isSameName(as: speaker.name) }.map { name in
            Candidate(
                name: name, soundsAlike: alike.contains(name),
                meetings: known.first { $0.name.isSameName(as: name) }?.meetings ?? 0)
        }
    }

    /// Whether the project knows someone of this name with quite another voice.
    func soundsUnlike(_ name: String, _ speaker: Speaker, project: UUID?) -> Bool {
        guard let print = speaker.print,
            let voice = voices(of: project).first(where: { $0.name.isSameName(as: name) }), voice.id != speaker.voiceID
        else {
            return false
        }
        return voice.closeness(to: print, speaker.evidence) < KnownVoice.unlike
    }

    /// Names, the most likely first.
    private func soundsLike(_ speaker: Speaker, in meeting: UUID, project: UUID?) -> [String] {
        guard let print = speaker.print else {
            return []
        }
        let named = (speakers[meeting] ?? []).filter { !$0.name.isEmpty && $0.id != speaker.id }.compactMap { other in
            other.print.map { (other.name, KnownVoice.closeness($0, other.evidence, print, speaker.evidence)) }
        }
        let known = voices(of: project).map { ($0.name, $0.closeness(to: print, speaker.evidence)) }
        var names: [String] = []
        for (name, closeness) in (named + known).sorted(by: { $0.1 > $1.1 })
        where closeness >= KnownVoice.likely && !names.contains(where: { $0.isSameName(as: name) }) {
            names.append(name)
        }
        return names
    }

    func load(_ meeting: UUID) async {
        await read {
            self.speakers[meeting] = try await self.store.speakers(of: meeting)
        }
    }

    func loadVoices() async {
        await read {
            self.voices = try await self.store.voices()
            self.people = try await self.store.people()
        }
    }

    /// Where a voice can be heard: the newest meeting whose sound is still there.
    func sample(of voice: UUID, _ player: VoicePlayer) async -> VoiceSample? {
        try? await store.samples(of: voice).first(where: player.canPlay)
    }

    private func read(_ body: () async throws -> Void) async {
        do {
            try await body()
        } catch {
            AppLogger.library.error("Cannot read speakers: \(String(describing: error), privacy: .private)")
        }
    }

    // MARK: Changes

    func name(_ speaker: Speaker, _ name: String, remembersVoice: Bool, in meeting: UUID) async {
        await change(meeting) {
            try await self.store.nameSpeaker(speaker.id, name, remembersVoice: remembersVoice)
        }
    }

    func removeName(of speaker: Speaker, in meeting: UUID) async {
        await change(meeting) { try await self.store.removeName(of: speaker.id) }
    }

    func merge(_ speaker: Speaker, into other: Speaker, in meeting: UUID) async {
        await change(meeting) { try await self.store.mergeSpeaker(speaker.id, into: other.id) }
    }

    func setAuthor(_ author: Author, of line: TranscriptLine, in meeting: UUID) async {
        await change(meeting) { try await self.store.setAuthor(author, of: line.id) }
    }

    func setNewAuthor(_ name: String, of line: TranscriptLine, in meeting: UUID) async {
        await change(meeting) { try await self.store.setNewAuthor(name, of: line.id) }
    }

    func delete(_ voice: KnownVoice) async {
        await change(nil) { try await self.store.deleteVoice(voice.id) }
    }

    func deleteVoices(of project: UUID) async {
        await change(nil) { try await self.store.deleteVoices(of: project) }
    }

    private func change(_ meeting: UUID?, _ body: () async throws -> Void) async {
        do {
            try await body()
        } catch {
            onFailure(error)
        }
        // A deleted voice changes the speakers of every meeting that was opened.
        for opened in meeting.map({ [$0] }) ?? Array(speakers.keys) {
            await load(opened)
        }
        if let meeting {
            await transcripts.load(meeting, again: true)
        }
        await loadVoices()
    }

    // MARK: Telling apart

    func recordingStarted(_ meeting: UUID) {
        guard let model else {
            return
        }
        let voices = TrackVoices(url: files.file(.app, of: meeting), model: model)
        let wait = wait
        let task = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    try await wait()
                    if let heard = try await voices.listen(isComplete: false) {
                        await self?.show(heard, in: meeting)
                    }
                }
            } catch {
                // The pass after the meeting starts where this one stopped.
                if !(error is CancellationError) {
                    AppLogger.capture.error("Speakers stopped: \(String(describing: error), privacy: .private)")
                }
            }
        }
        followers[meeting] = Follower(voices: voices, task: task)
    }

    private func show(_ heard: Diarization, in meeting: UUID) async {
        let known = (try? await known(to: meeting)) ?? []
        guard followers[meeting] != nil else {
            return
        }
        let names = KnownVoice.recognize(heard, among: known).mapValues(\.name)
        live[meeting] = Preliminary(heard: heard, names: names)
    }

    func transcriptEnded(_ meeting: UUID, isComplete: Bool) async {
        let follower = followers.removeValue(forKey: meeting)
        follower?.task.cancel()
        await follower?.task.value
        if isComplete {
            await settle(meeting, follower?.voices)
        }
        live[meeting] = nil
    }

    func forget(_ meeting: UUID) {
        followers.removeValue(forKey: meeting)?.task.cancel()
        live[meeting] = nil
        speakers[meeting] = nil
        running.remove(meeting)
        failed.remove(meeting)
    }

    /// Tells the speakers of meetings apart that the app could not finish before it quit, one after another.
    func finishOld() async {
        await loadVoices()
        guard model != nil else {
            return
        }
        await read {
            for meeting in try await self.store.meetingsWithoutSpeakers() where !self.running.contains(meeting) {
                await self.settle(meeting, nil)
            }
        }
    }

    /// Replaces the preliminary speakers by the final ones, in the library and on screen.
    private func settle(_ meeting: UUID, _ followed: TrackVoices?) async {
        guard let model else {
            return
        }
        running.insert(meeting)
        failed.remove(meeting)
        do {
            let voices = followed ?? TrackVoices(url: files.file(.app, of: meeting), model: model)
            let lines = try await store.phrases(of: meeting).filter { $0.track == .app }
            let labels = try await labels(for: lines, of: meeting, voices)
            try await store.setSpeakers(labels, of: meeting)
            await load(meeting)
            await transcripts.load(meeting, again: true)
            await loadVoices()
        } catch LibraryError.meetingNotFound {
            // Deleted meanwhile.
        } catch {
            // Not marked, so the next launch tries again.
            failed.insert(meeting)
            AppLogger.capture.error("Cannot tell speakers apart: \(String(describing: error), privacy: .private)")
        }
        running.remove(meeting)
    }

    func labels(for lines: [TranscriptLine], of meeting: UUID) async throws -> SpeakerLabels? {
        guard let model else {
            return nil
        }
        return try await labels(
            for: lines, of: meeting, TrackVoices(url: files.file(.app, of: meeting), model: model))
    }

    private func labels(
        for lines: [TranscriptLine], of meeting: UUID, _ voices: TrackVoices
    ) async throws -> SpeakerLabels {
        let heard = try await voices.listen(isComplete: true) ?? .empty
        return SpeakerLabels(lines, heard: heard, known: try await known(to: meeting))
    }

    func transcriptRenewed(_ meeting: UUID) async {
        if speakers[meeting] != nil {
            await load(meeting)
        }
        await loadVoices()
    }

    private func known(to meeting: UUID) async throws -> [KnownVoice] {
        let project = try await store.meetings().first { $0.id == meeting }?.projectID
        return try await store.voices().filter { $0.projectID == project }
    }
}

/// The voices of one track, followed while the file grows.
private actor TrackVoices {
    private let url: URL
    private var diarizer: Diarizer
    private var reader: TrackFileReader?
    private var lastWindows = 0

    init(url: URL, model: any VoiceAnalyzing) {
        self.url = url
        diarizer = Diarizer(model: model)
    }

    /// - Returns: who spoke when so far; nil when there is too little new sound to look again.
    func listen(isComplete: Bool) async throws -> Diarization? {
        reader = reader ?? TrackFileReader(at: url)
        guard let reader else {
            return nil
        }
        var next = diarizer
        try await next.advance(isComplete: isComplete) { try reader.read(from: $0, count: $1) }
        diarizer = next
        // Grouping takes longer the longer the meeting is, so it is done less often then.
        guard isComplete || diarizer.windows - lastWindows > diarizer.windows / 150 else {
            return nil
        }
        lastWindows = diarizer.windows
        return diarizer.result()
    }
}

/// A name the owner can give a speaker with one click.
struct Candidate: Equatable, Identifiable {
    var id: String { name.lowercased() }
    let name: String
    let soundsAlike: Bool
    /// In how many meetings of the project.
    let meetings: Int
}

extension String {
    func isSameName(as other: String) -> Bool {
        localizedCaseInsensitiveCompare(other) == .orderedSame
    }
}
