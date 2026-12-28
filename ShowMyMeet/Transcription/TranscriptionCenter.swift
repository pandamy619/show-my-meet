import Foundation
import Observation
import Synchronization

/// Who said a line.
enum Author: Sendable, Hashable {
    /// The owner.
    case me
    /// Someone on the other side; who exactly is not known (yet).
    case others
    case speaker(UUID)
}

/// One line of a transcript.
struct TranscriptLine: Sendable, Identifiable, Equatable {
    let id: UUID
    let track: Track
    let phrase: TranscriptPhrase
    var author: Author

    /// - Parameter author: by default the owner on the microphone's track and someone else on the app's.
    init(id: UUID = UUID(), track: Track, phrase: TranscriptPhrase, author: Author? = nil) {
        self.id = id
        self.track = track
        self.phrase = phrase
        self.author = author ?? (track == .microphone ? .me : .others)
    }
}

/// Follows meetings while they are transcribed.
@MainActor
protocol TranscriptObserver: AnyObject {
    func recordingStarted(_ meeting: UUID)
    /// - Parameter isComplete: false when the transcript has gaps and is made again at the next launch.
    func transcriptEnded(_ meeting: UUID, isComplete: Bool) async
    /// Tells the speakers in lines of the app's track apart, nil when the app was built without the voice models.
    func labels(for lines: [TranscriptLine], of meeting: UUID) async throws -> SpeakerLabels?
    /// The transcript was replaced by a newer one.
    func transcriptRenewed(_ meeting: UUID) async
    /// The meeting was deleted.
    func forget(_ meeting: UUID)
}

/// Transcribes meetings while they are recorded, and finishes the ones the app could not finish before it quit.
@MainActor
@Observable
final class TranscriptionCenter {
    /// Lines of the meetings that were opened or are being transcribed, in the order they were said.
    private(set) var lines: [UUID: [TranscriptLine]] = [:]
    private(set) var drafts: [UUID: [Track: TranscriptPhrase]] = [:]
    /// Meetings being transcribed now.
    private(set) var running: Set<UUID> = []
    private(set) var failed: Set<UUID> = []
    /// Meetings a newer model transcribes again. The old transcript stays until the new one is complete.
    private(set) var renewing: Set<UUID> = []

    /// The app was built without the speech model.
    var hasModel: Bool { recognizer != nil }

    @ObservationIgnored weak var observer: (any TranscriptObserver)?
    @ObservationIgnored private let recognizer: (any SpeechRecognizing)?
    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let files: RecordingFiles
    @ObservationIgnored private let wait: @Sendable () async throws -> Void
    @ObservationIgnored private var recordings: [UUID: Recording] = [:]

    private struct Recording {
        let task: Task<Void, Never>
        let end: EndFlag
    }

    /// Set when recording has closed the files.
    private final class EndFlag: Sendable {
        let isSet: Mutex<Bool>

        init(_ value: Bool) {
            isSet = Mutex(value)
        }
    }

    init(
        recognizer: (any SpeechRecognizing)?, store: LibraryStore, files: RecordingFiles,
        wait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(100)) }
    ) {
        self.recognizer = recognizer
        self.store = store
        self.files = files
        self.wait = wait
    }

    // MARK: Recording

    func recordingStarted(_ meeting: UUID) {
        start(meeting, isRecorded: false)
        observer?.recordingStarted(meeting)
    }

    /// The files are complete: transcribe what is left of them.
    func recordingEnded(_ meeting: UUID) {
        recordings[meeting]?.end.isSet.withLock { $0 = true }
    }

    /// The meeting was deleted.
    func forget(_ meeting: UUID) {
        recordings.removeValue(forKey: meeting)?.task.cancel()
        running.remove(meeting)
        failed.remove(meeting)
        lines[meeting] = nil
        drafts[meeting] = nil
        observer?.forget(meeting)
    }

    /// Transcribes meetings from the start whose transcript was never finished, one after another.
    func finishOld() async {
        guard hasModel else {
            return
        }
        do {
            for meeting in try await store.untranscribedMeetings() where recordings[meeting] == nil {
                try await store.deletePhrases(of: meeting)
                lines[meeting] = nil
                start(meeting, isRecorded: true)
                await recordings[meeting]?.task.value
            }
        } catch {
            AppLogger.library.error("Cannot finish transcripts: \(String(describing: error), privacy: .private)")
        }
    }

    /// Transcribes meetings again that an earlier model transcribed, one after another, while their sound is there.
    func renewOld() async {
        guard let recognizer else {
            return
        }
        do {
            for meeting in try await store.meetingsTranscribed(without: recognizer.name)
            where recordings[meeting] == nil && files.hasAudio(of: meeting) {
                renewing.insert(meeting)
                await renew(meeting, with: recognizer)
                renewing.remove(meeting)
            }
        } catch {
            AppLogger.library.error("Cannot renew transcripts: \(String(describing: error), privacy: .private)")
        }
    }

    /// Reads the saved lines of a meeting that is being opened, or that were changed.
    func load(_ meeting: UUID, again: Bool = false) async {
        guard again || lines[meeting] == nil, recordings[meeting] == nil else {
            return
        }
        do {
            let saved = try await store.phrases(of: meeting)
            // It may have started while the store was read.
            if recordings[meeting] == nil {
                lines[meeting] = saved
            }
        } catch {
            AppLogger.library.error("Cannot read a transcript: \(String(describing: error), privacy: .private)")
        }
    }

    // MARK: Work

    private func start(_ meeting: UUID, isRecorded: Bool) {
        guard let recognizer, recordings[meeting] == nil else {
            return
        }
        let end = EndFlag(isRecorded)
        running.insert(meeting)
        failed.remove(meeting)
        lines[meeting] = lines[meeting] ?? []
        let (files, wait) = (files, wait)
        let task = Task { [weak self] in
            let isComplete = await withTaskGroup(of: Bool.self) { group in
                for track in Track.allCases {
                    let work = TrackTranscription(
                        url: files.file(track, of: meeting), recognizer: recognizer,
                        isEnded: { end.isSet.withLock { $0 } }, wait: wait)
                    group.addTask {
                        do {
                            try await work.run { await self?.receive($0, track: track, meeting: meeting) }
                            return true
                        } catch {
                            AppLogger.capture.error(
                                "Transcription stopped: \(String(describing: error), privacy: .private)")
                            return false
                        }
                    }
                }
                var isComplete = true
                for await result in group {
                    isComplete = isComplete && result
                }
                return isComplete
            }
            await self?.finished(meeting, isComplete: isComplete)
        }
        recordings[meeting] = Recording(task: task, end: end)
    }

    /// The library is changed only once everything is there, so a failure or a quit leaves the old transcript.
    private func renew(_ meeting: UUID, with recognizer: any SpeechRecognizing) async {
        do {
            var lines: [Track: [TranscriptLine]] = [:]
            for track in Track.allCases {
                let work = TrackTranscription(
                    url: files.file(track, of: meeting), recognizer: recognizer, isEnded: { true }, wait: wait)
                lines[track] = try await work.phrases().map { TranscriptLine(track: track, phrase: $0) }
            }
            let others = lines[.app] ?? []
            let labels = try await observer?.labels(for: others, of: meeting)
            let renewed = RenewedTranscript(
                own: lines[.microphone] ?? [], others: labels ?? SpeakerLabels(others, heard: .empty, known: []),
                hasSpeakers: labels != nil)
            try await store.renewTranscript(of: meeting, with: renewed, model: recognizer.name)
            if self.lines[meeting] != nil {
                await load(meeting, again: true)
            }
            await observer?.transcriptRenewed(meeting)
        } catch LibraryError.meetingNotFound {
            // Deleted meanwhile.
        } catch {
            AppLogger.capture.error("Cannot renew a transcript: \(String(describing: error), privacy: .private)")
        }
    }

    private func receive(_ output: TrackTranscription.Output, track: Track, meeting: UUID) async {
        // Results of a meeting that was deleted meanwhile.
        guard recordings[meeting] != nil else {
            return
        }
        switch output {
        case .draft(let phrase):
            drafts[meeting, default: [:]][track] = phrase
        case .phrases(let phrases):
            let new = phrases.map { TranscriptLine(track: track, phrase: $0) }
            lines[meeting, default: []].insertInOrder(new)
            do {
                try await store.addPhrases(new, to: meeting)
            } catch LibraryError.meetingNotFound {
                // Deleted while the phrase was on its way.
            } catch {
                failed.insert(meeting)
                AppLogger.library.error("Cannot save a phrase: \(String(describing: error), privacy: .private)")
            }
        }
    }

    private func finished(_ meeting: UUID, isComplete: Bool) async {
        guard recordings.removeValue(forKey: meeting) != nil else {
            return
        }
        drafts[meeting] = nil
        running.remove(meeting)
        guard isComplete, !failed.contains(meeting) else {
            // Not marked as transcribed, so the next launch tries again.
            failed.insert(meeting)
            await observer?.transcriptEnded(meeting, isComplete: false)
            return
        }
        do {
            try await store.setTranscribed(meeting, by: recognizer?.name ?? "")
        } catch {
            AppLogger.library.error("Cannot finish a transcript: \(String(describing: error), privacy: .private)")
        }
        await observer?.transcriptEnded(meeting, isComplete: true)
    }
}

extension [TranscriptLine] {
    /// The two tracks are transcribed at their own pace, so a line may belong before lines that are already there.
    mutating func insertInOrder(_ new: [TranscriptLine]) {
        for line in new {
            let index = lastIndex { $0.phrase.start <= line.phrase.start }.map { $0 + 1 } ?? 0
            insert(line, at: index)
        }
    }
}
