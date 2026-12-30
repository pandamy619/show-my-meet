import AppKit
import Foundation

/// Builds the app's objects and owns them while it runs: the one place that wires them together.
@MainActor
final class AppContainer {
    let library: LibraryModel
    let recorder: RecordingCoordinator
    let settings = AppSettings(defaults: .standard)
    let models = ModelChoice(defaults: .standard)
    let download: ModelDownload
    let transcripts: TranscriptionCenter
    let speakers: SpeakerCenter
    let summaries: SummaryCenter
    let player: VoicePlayer
    private let store: LibraryStore
    private let windowPrivacy: WindowPrivacy
    private let retention: AudioRetention

    init() throws {
        let folder = URL.applicationSupportDirectory.appending(path: "ShowMyMeet", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = LibraryStore(
            modelContainer: try LibraryStore.makeContainer(at: folder.appending(path: "Library.store")))
        let files = RecordingFiles(root: folder.appending(path: "Meetings", directoryHint: .isDirectory))
        download = ModelDownload(folder: folder.appending(path: "Models", directoryHint: .isDirectory), models: models)
        let microphone = MicrophoneRouter(source: Microphone())
        let library = LibraryModel(store: store, files: files)
        let transcripts = TranscriptionCenter(
            recognizer: SpeechModel(bundle: .main), store: store, files: files)
        speakers = SpeakerCenter(
            model: VoiceModel(bundle: .main), store: store, files: files, transcripts: transcripts)
        summaries = SummaryCenter(store: store, models: models)
        player = VoicePlayer(files: files)
        retention = AudioRetention(store: store, files: files, settings: settings)
        recorder = RecordingCoordinator(
            services: RecordingCoordinator.Services(
                apps: SystemAudioApps(), store: store, settings: settings, files: files, microphone: microphone,
                transcripts: transcripts,
                makeCapture: { meeting, app in
                    MeetingCapture(
                        meeting: meeting, app: ProcessTap(processes: app.processes),
                        volume: AppVolume(processes: app.processes), microphone: microphone, files: files)
                },
                frontmostApp: { NSWorkspace.shared.frontmostApplication?.bundleURL?.path },
                now: { Date() }))
        windowPrivacy = WindowPrivacy(hidesWindows: settings.hidesWindows)
        self.store = store
        self.library = library
        self.transcripts = transcripts
        connect()
    }

    /// Tells the parts of the app about each other. They live as long as the app, so nothing has to be weak.
    private func connect() {
        let (library, summaries, transcripts) = (library, summaries, transcripts)
        let (recorder, player, retention, windowPrivacy) = (recorder, player, retention, windowPrivacy)
        speakers.onFailure = { library.fail($0) }
        speakers.onSettled = { await summaries.meetingSettled($0) }
        speakers.onChange = { await summaries.loadTasks() }
        summaries.onFailure = { library.fail($0) }
        summaries.isBusy = { !recorder.recordings.isEmpty }
        library.onDelete = {
            transcripts.forget($0)
            summaries.forget($0)
        }
        recorder.onLibraryChange = {
            await library.reload()
            if !recorder.recordings.isEmpty {
                // The microphone would record it, and the others would hear it.
                player.meetings.pause()
                player.stop()
            }
        }
        retention.onDelete = { meeting in
            if player.meetings.meeting == meeting {
                player.meetings.stop()
            }
        }
        library.audioDays = settings.audioDays
        library.expiredAudio = { days in (try? await retention.expired(after: days).count) ?? 0 }
        library.excessAudio = { limits in (try? await retention.excess(over: limits).count) ?? 0 }
        library.onAudioLimit = { await retention.apply() }
        settings.onAudioDaysChange = { days in
            library.audioDays = days
            Task { await retention.apply() }
        }
        settings.onHidesWindowsChange = { windowPrivacy.hidesWindows = $0 }
    }

    func run() async {
        do {
            let interrupted = try await store.closeInterrupted()
            if interrupted > 0 {
                AppLogger.library.notice("Kept \(interrupted) meetings interrupted by the last quit")
            }
            try await store.inbox(now: Date())
        } catch {
            AppLogger.library.error("Cannot prepare the library: \(String(describing: error), privacy: .private)")
        }
        await library.reload()
        async let old: Void = finishOld()
        await recorder.run()
        await old
    }

    /// What the last run could not finish: transcripts first, speakers need them. Then what a newer model does better.
    private func finishOld() async {
        await speakers.loadVoices()
        await transcripts.finishOld()
        await speakers.finishOld()
        await summaries.finishOld()
        await transcripts.renewOld()
        // After everything that needs the sound.
        await retention.run()
    }
}
