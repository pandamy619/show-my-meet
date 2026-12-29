import Foundation
import Observation

/// A meeting that is being recorded right now.
struct ActiveRecording: Identifiable, Equatable {
    let id: UUID
    let app: AudioApp
    let startedAt: Date
    /// Not confirmed yet: too short to be a call so far, or waiting for the owner's answer.
    var isDraft: Bool
    /// Started by hand, so only the owner ends it.
    let isManual: Bool
}

/// A call in an app without a rule. It is already being recorded; the owner decides whether to keep it.
struct RecordingQuestion: Identifiable, Equatable {
    var id: UUID { meetingID }
    let meetingID: UUID
    let app: SourceApp
}

/// Decides what is recorded: turns calls noticed by `CallDetector` and the owner's clicks into meetings.
@MainActor
@Observable
final class RecordingCoordinator {
    struct Services {
        let apps: any AudioAppListing
        let store: LibraryStore
        let settings: AppSettings
        let files: RecordingFiles
        let microphone: MicrophoneRouter
        let transcripts: TranscriptionCenter
        let makeCapture: @MainActor (UUID, AudioApp) -> any MeetingCapturing
        /// Bundle path of the app in front, to know in which of two calls the owner speaks.
        let frontmostApp: @MainActor () -> String?
        let now: @MainActor () -> Date
    }

    private(set) var apps: [AudioApp] = []
    private(set) var recordings: [ActiveRecording] = []
    private(set) var questions: [RecordingQuestion] = []
    /// The meeting the microphone belongs to, when several are recorded.
    private(set) var speakingIn: UUID?
    /// The loudness of the running recordings, once a second.
    private(set) var levels: [UUID: MeetingLevels] = [:]
    /// Calls the owner turned down, from 0 to 1. The others are at 1. Lasts as long as the recording.
    private(set) var volumes: [UUID: Float] = [:]
    /// Calls whose volume could not be changed.
    private(set) var volumeFailures: Set<UUID> = []
    /// The time of the last look at the apps, for running clocks.
    private(set) var now: Date
    /// The last recording could not start. Cleared by the next one that does.
    private(set) var failedApp: SourceApp?
    /// Called after meetings were added, changed or removed.
    @ObservationIgnored var onLibraryChange: @MainActor () async -> Void = {}

    @ObservationIgnored private let services: Services
    @ObservationIgnored private var detector = CallDetector()
    @ObservationIgnored private var captures: [UUID: any MeetingCapturing] = [:]
    /// Drafts whose call ended before the owner answered.
    @ObservationIgnored private var ended: [UUID: Date] = [:]
    @ObservationIgnored private var lastFrontmost: String?

    init(services: Services) {
        self.services = services
        now = services.now()
    }

    /// Looks at the apps once. Called every half second by `run`.
    func tick() async {
        apps = await services.apps.current()
        now = services.now()
        detector.timing.silence = TimeInterval(services.settings.silence)
        let watched = apps.filter { !services.settings.ignores($0.source) }
        for event in detector.update(watched, at: now) {
            await handle(event)
        }
        for recording in recordings {
            if let app = apps.first(where: { $0.id == recording.app.id }) {
                await captures[recording.id]?.follow(app.processes)
            }
            if let capture = captures[recording.id] {
                levels[recording.id] = await capture.levels()
            }
        }
        await followFrontmostApp()
    }

    func run() async {
        while !Task.isCancelled {
            await tick()
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    // MARK: The owner's actions

    /// - Parameter project: where the meeting goes. nil leaves it to the app's rule.
    func startByHand(_ app: AudioApp, in project: UUID? = nil) async {
        guard recording(of: app.id) == nil else {
            return
        }
        // The list of a menu may be older than the app's present processes.
        let app = apps.first { $0.id == app.id } ?? app
        let ruled = await route(for: app.source).projectID
        await start(app, projectID: project ?? ruled, isManual: true)
        if let id = recording(of: app.id)?.id {
            await confirm(id)
        }
    }

    func stop(_ meetingID: UUID) async {
        guard let recording = recordings.first(where: { $0.id == meetingID }) else {
            return
        }
        // Stopping by hand is an answer too: the owner wants what was recorded.
        questions.removeAll { $0.meetingID == meetingID }
        await finish(recording, keep: true)
    }

    /// The owner's answer to a call in an app without a rule.
    /// - Parameters:
    ///   - title: the name of the meeting. An empty one leaves it as it is.
    ///   - remember: make it a rule for the app.
    func answer(
        _ question: RecordingQuestion, keepIn projectID: UUID, title: String = "", remember: Bool
    ) async {
        guard questions.contains(question) else {
            return
        }
        questions.removeAll { $0 == question }
        let id = question.meetingID
        await save {
            try await self.services.store.moveMeeting(id, to: projectID)
            if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try await self.services.store.renameMeeting(id, to: title)
            }
            if remember {
                try await self.services.store.setRule(question.app, projectID: projectID, startMode: .automatic)
            }
        }
        if let endedAt = ended.removeValue(forKey: id) {
            await complete(id, at: endedAt)
        } else {
            await confirm(id)
        }
    }

    /// The owner does not want this call: stop and delete what was recorded.
    func decline(_ question: RecordingQuestion) async {
        guard questions.contains(question) else {
            return
        }
        questions.removeAll { $0 == question }
        ended[question.meetingID] = nil
        if let recording = recordings.first(where: { $0.id == question.meetingID }) {
            await finish(recording, keep: false)
        } else {
            await remove(question.meetingID)
        }
    }

    func speak(in meetingID: UUID) async {
        guard recordings.contains(where: { $0.id == meetingID }) else {
            return
        }
        speakingIn = meetingID
        await services.microphone.select(meetingID)
    }

    /// Ends everything before the app quits, so files are closed and meetings are complete.
    func stopAll() async {
        for recording in recordings {
            await finish(recording, keep: true)
        }
        for (id, date) in ended {
            await complete(id, at: date)
        }
        ended = [:]
        questions = []
    }

    // MARK: Calls

    private func handle(_ event: CallDetector.Event) async {
        switch event {
        case .began(let app):
            let route = await route(for: app.source)
            guard route.startMode != .manual, recording(of: app.id) == nil else {
                return
            }
            await start(app, projectID: route.projectID, isManual: false)
        case .confirmed(let app):
            guard let recording = recording(of: app.id), recording.isDraft else {
                return
            }
            if await route(for: app.source).startMode == .automatic {
                await confirm(recording.id)
            } else {
                questions.append(RecordingQuestion(meetingID: recording.id, app: app.source))
            }
        case .discarded(let id):
            if let recording = recording(of: id), !recording.isManual {
                await finish(recording, keep: false)
            }
        case .ended(let id):
            if let recording = recording(of: id), !recording.isManual {
                await finish(recording, keep: true)
            }
        }
    }

    private func recording(of appID: String) -> ActiveRecording? {
        recordings.first { $0.app.id == appID }
    }

    private func route(for app: SourceApp) async -> Route {
        do {
            return Route.resolve(
                bundleID: app.bundleID, rules: try await services.store.rules(), otherApps: services.settings.otherApps)
        } catch {
            // Without the rules nothing is recorded silently: ask.
            AppLogger.library.error("Cannot read the rules: \(String(describing: error), privacy: .private)")
            return Route(projectID: nil, startMode: .ask)
        }
    }

    private func start(_ app: AudioApp, projectID: UUID?, isManual: Bool) async {
        let id = UUID()
        let now = services.now()
        let recording = ActiveRecording(id: id, app: app, startedAt: now, isDraft: true, isManual: isManual)
        // Before the first suspension: a second click or tick must see that this app is being recorded.
        recordings.append(recording)
        let capture = services.makeCapture(id, app)
        captures[id] = capture
        do {
            try await services.store.addDraft(
                id, app: app.source, title: app.source.name, projectID: projectID, now: now)
            try await capture.start()
            services.transcripts.recordingStarted(id)
            failedApp = nil
            speakingIn = speakingIn ?? id
        } catch {
            AppLogger.capture.error("Cannot record: \(String(describing: error), privacy: .private)")
            failedApp = app.source
            recordings.removeAll { $0.id == id }
            captures[id] = nil
            await remove(id)
        }
        await onLibraryChange()
    }

    private func confirm(_ id: UUID) async {
        guard let index = recordings.firstIndex(where: { $0.id == id }) else {
            return
        }
        recordings[index].isDraft = false
        await save { try await self.services.store.setStatus(.recording, of: id) }
    }

    private func finish(_ recording: ActiveRecording, keep: Bool) async {
        guard recordings.contains(where: { $0.id == recording.id }) else {
            return
        }
        recordings.removeAll { $0.id == recording.id }
        levels[recording.id] = nil
        volumes[recording.id] = nil
        volumeFailures.remove(recording.id)
        let endedAt = services.now()
        await captures.removeValue(forKey: recording.id)?.stop()
        services.transcripts.recordingEnded(recording.id)
        if speakingIn == recording.id {
            speakingIn = recordings.count == 1 ? recordings.first?.id : nil
        }
        if !keep {
            await remove(recording.id)
        } else if questions.contains(where: { $0.meetingID == recording.id }) {
            ended[recording.id] = endedAt
        } else {
            await complete(recording.id, at: endedAt)
        }
    }

    private func complete(_ id: UUID, at date: Date) async {
        await save { try await self.services.store.setStatus(.completed, of: id, endedAt: date) }
    }

    /// The row first, then the audio: a failure in between leaves files without a meeting, never the reverse.
    private func remove(_ id: UUID) async {
        services.transcripts.forget(id)
        await save {
            do {
                try await self.services.store.deleteMeeting(id)
            } catch LibraryError.meetingNotFound {
                // It never got a row.
            }
            try self.services.files.delete(id)
        }
    }

    private func save(_ change: () async throws -> Void) async {
        do {
            try await change()
        } catch {
            AppLogger.library.error("Cannot save a meeting: \(String(describing: error), privacy: .private)")
        }
        await onLibraryChange()
    }

    /// The owner speaks in the call whose app they switched to. A choice made by hand holds until the next switch.
    private func followFrontmostApp() async {
        let frontmost = services.frontmostApp()
        guard frontmost != lastFrontmost else {
            return
        }
        lastFrontmost = frontmost
        if recordings.count > 1, let frontmost, let recording = recording(of: frontmost) {
            await speak(in: recording.id)
        }
    }
}

// MARK: Volume

extension RecordingCoordinator {
    func volume(of meetingID: UUID) -> Float {
        volumes[meetingID] ?? 1
    }

    /// Changes how loud the owner hears a call. The recording is not affected.
    func setVolume(_ volume: Float, of meetingID: UUID) async {
        guard recordings.contains(where: { $0.id == meetingID }), let capture = captures[meetingID] else {
            return
        }
        volumes[meetingID] = min(max(volume, 0), 1)
        do {
            // A dragged slider sends many values, and the last one counts.
            try await capture.setVolume(self.volume(of: meetingID))
            volumeFailures.remove(meetingID)
        } catch {
            AppLogger.capture.error("Cannot change a volume: \(String(describing: error), privacy: .public)")
            volumes[meetingID] = nil
            volumeFailures.insert(meetingID)
            try? await capture.setVolume(1)
        }
    }
}
