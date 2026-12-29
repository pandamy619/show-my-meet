import Foundation
import Synchronization
import Testing

@testable import ShowMyMeet

@MainActor
struct RecordingCoordinatorTests {
    private actor FakeApps: AudioAppListing {
        private var apps: [AudioApp] = []
        func current() -> [AudioApp] { apps }
        func set(_ apps: [AudioApp]) { self.apps = apps }
    }

    private actor FakeCapture: MeetingCapturing {
        private(set) var log: [String] = []
        private let files: RecordingFiles
        private let meeting: UUID
        private let fails: Bool

        init(files: RecordingFiles, meeting: UUID, fails: Bool) {
            self.files = files
            self.meeting = meeting
            self.fails = fails
        }

        func start() async throws {
            log.append("start")
            try files.prepare(meeting)
            if fails { throw FakeFailure() }
        }
        func follow(_ processes: [UInt32]) { log.append("follow \(processes)") }
        func setVolume(_ volume: Float) throws {
            log.append("volume \(volume)")
            if volume == 0.13 { throw FakeFailure() }
        }
        func levels() -> MeetingLevels { MeetingLevels(microphone: [0.1], app: [0.2]) }
        func stop() { log.append("stop") }
    }

    private final class World {
        var now = Date.start
        var frontmost: String?
        var captureFails = false
        var captures: [FakeCapture] = []
    }

    private let library: TemporaryLibrary
    private let files: RecordingFiles
    private let apps = FakeApps()
    private let world = World()
    private let settings: AppSettings
    private let coordinator: RecordingCoordinator
    private var store: LibraryStore { library.store }

    private let telegram = AudioApp.fake(.telegram, microphone: true, sound: true)
    private let link = AudioApp.fake(.link, microphone: true, sound: true)

    init() throws {
        library = try TemporaryLibrary()
        let files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
        let world = world
        let settings = AppSettings(defaults: try #require(UserDefaults(suiteName: library.folder.path)))
        self.settings = settings
        self.files = files
        coordinator = RecordingCoordinator(
            services: RecordingCoordinator.Services(
                apps: apps, store: library.store, settings: settings, files: files,
                microphone: MicrophoneRouter(source: FakeSource()),
                transcripts: TranscriptionCenter(recognizer: nil, store: library.store, files: files),
                makeCapture: { meeting, _ in
                    let capture = FakeCapture(files: files, meeting: meeting, fails: world.captureFails)
                    world.captures.append(capture)
                    return capture
                }, frontmostApp: { world.frontmost }, now: { world.now }))
    }

    /// Lets `seconds` pass with these apps, looking twice a second as the app does.
    private func pass(_ seconds: Double, with current: AudioApp...) async {
        await apps.set(current)
        for _ in 0..<Int(seconds * 2) {
            await coordinator.tick()
            world.now += 0.5
        }
    }

    private func hasAudio(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: files.folder(of: id).path)
    }

    @Test func eachCallHasItsOwnVolumeUntilItEnds() async throws {
        await pass(2, with: telegram, link)
        let ids = coordinator.recordings.map(\.id)
        try #require(ids.count == 2)
        await coordinator.setVolume(0.4, of: ids[1])
        #expect(ids.map(coordinator.volume) == [1, 0.4])
        #expect(await world.captures[1].log.contains("volume 0.4"))
        #expect(await world.captures[0].log.allSatisfy { !$0.hasPrefix("volume") })
        await coordinator.setVolume(3, of: ids[1])
        #expect(coordinator.volume(of: ids[1]) == 1)
        // A volume that could not be set is not shown as if it were.
        await coordinator.setVolume(0.13, of: ids[1])
        #expect(coordinator.volume(of: ids[1]) == 1)
        #expect(coordinator.volumeFailures == [ids[1]])
        #expect(await world.captures[1].log.last == "volume 1.0")
        await coordinator.setVolume(0, of: ids[1])
        #expect(coordinator.volumeFailures.isEmpty)
        await coordinator.stop(ids[1])
        #expect(coordinator.volumes.isEmpty)
        await coordinator.setVolume(0.5, of: ids[1])
        #expect(coordinator.volumes.isEmpty, "a meeting that is over has no volume")
    }

    @Test func aRuleRecordsWithoutAsking() async throws {
        let work = try await store.createProject(name: "Work", now: .start)
        try await store.setRule(.telegram, projectID: work.id, startMode: .automatic)
        await pass(1, with: telegram)
        #expect(coordinator.recordings.map(\.isDraft) == [true], "the first words are recorded before it is a call")
        await pass(10, with: telegram)
        #expect(coordinator.recordings.map(\.isDraft) == [false])
        #expect(coordinator.questions.isEmpty)
        await pass(62, with: .fake(.telegram))
        #expect(coordinator.recordings.isEmpty)
        let meeting = try #require(try await store.meetings().first)
        #expect(meeting.projectID == work.id)
        #expect(meeting.status == .completed)
        #expect(meeting.startedAt == .start)
        #expect(await world.captures.first?.log.last == "stop")
    }

    @Test func anUnknownAppAsksAndRemembersTheAnswer() async throws {
        let client = try await store.createProject(name: "Client", now: .start)
        await pass(5, with: link)
        let question = try #require(coordinator.questions.first)
        #expect(question.app == .link)
        await coordinator.answer(question, keepIn: client.id, remember: true)
        #expect(coordinator.questions.isEmpty)
        #expect(coordinator.recordings.map(\.isDraft) == [false])
        #expect(try await store.meetings().map(\.projectID) == [client.id])
        #expect(try await store.rules().map(\.startMode) == [.automatic])
    }

    @Test func theAnswerNamesTheMeeting() async throws {
        let inbox = try await store.inbox(now: .start)
        await pass(5, with: link, telegram)
        let (named, unnamed) = (try #require(coordinator.questions.first), try #require(coordinator.questions.last))
        await coordinator.answer(named, keepIn: inbox.id, title: " Planning ", remember: false)
        await coordinator.answer(unnamed, keepIn: inbox.id, title: "  ", remember: false)
        let titles = Dictionary(uniqueKeysWithValues: try await store.meetings().map { ($0.id, $0.title) })
        #expect(titles == [named.meetingID: "Planning", unnamed.meetingID: unnamed.app.name])
    }

    @Test func theProjectChosenByHandWinsOverTheRule() async throws {
        let ruled = try await store.createProject(name: "Ruled", now: .start)
        let chosen = try await store.createProject(name: "Chosen", now: .start)
        try await store.setRule(.telegram, projectID: ruled.id, startMode: .manual)
        await coordinator.startByHand(telegram, in: chosen.id)
        #expect(try await store.meetings().map(\.projectID) == [chosen.id])
        await coordinator.stopAll()
        await coordinator.startByHand(telegram)
        #expect(try await store.meetings().contains { $0.projectID == ruled.id }, "without a choice the rule decides")
        #expect(try await store.rules().map(\.projectID) == [ruled.id], "one recording does not change the rule")
    }

    @Test func decliningDeletesTheMeetingAndItsAudio() async throws {
        await pass(5, with: link)
        let question = try #require(coordinator.questions.first)
        #expect(hasAudio(question.meetingID))
        await coordinator.decline(question)
        #expect(coordinator.recordings.isEmpty)
        #expect(try await store.meetings().isEmpty)
        #expect(!hasAudio(question.meetingID))
        await pass(5, with: link)
        #expect(coordinator.recordings.isEmpty, "the same call is not offered again")
    }

    @Test func aCallThatEndedBeforeTheAnswerIsKeptUntilThen() async throws {
        await pass(5, with: link)
        await pass(62, with: .fake(.link))
        #expect(coordinator.recordings.isEmpty)
        let question = try #require(coordinator.questions.first)
        #expect(try await store.meetings().map(\.status) == [.draft])
        await coordinator.answer(question, keepIn: try await store.inbox(now: .start).id, remember: false)
        #expect(try await store.meetings().map(\.status) == [.completed])
        #expect(try await store.rules().isEmpty)
        #expect(hasAudio(question.meetingID))
    }

    @Test func aShortSignalLeavesNothingBehind() async throws {
        await pass(1, with: telegram)
        let id = try #require(coordinator.recordings.first?.id)
        await pass(1, with: .fake(.telegram, sound: true))
        #expect(coordinator.recordings.isEmpty)
        #expect(coordinator.questions.isEmpty)
        #expect(try await store.meetings().isEmpty)
        #expect(!hasAudio(id))
    }

    @Test func aManualAppIsRecordedOnlyByHand() async throws {
        let inbox = try await store.inbox(now: .start)
        try await store.setRule(.telegram, projectID: inbox.id, startMode: .manual)
        await pass(5, with: telegram)
        #expect(coordinator.recordings.isEmpty)
        await coordinator.startByHand(telegram)
        await coordinator.startByHand(telegram)
        #expect(coordinator.recordings.count == 1)
        await pass(120, with: .fake(.telegram))
        #expect(coordinator.recordings.count == 1, "only the owner ends it")
        let id = try #require(coordinator.recordings.first?.id)
        await coordinator.stop(id)
        #expect(try await store.meetings().map(\.status) == [.completed])
    }

    @Test func twoCallsAreTwoMeetingsAndTheMicrophoneFollowsTheAppInFront() async throws {
        await pass(5, with: telegram)
        await pass(5, with: telegram, link)
        #expect(coordinator.recordings.count == 2)
        let (first, second) = (coordinator.recordings[0].id, coordinator.recordings[1].id)
        #expect(coordinator.speakingIn == first)
        world.frontmost = link.id
        await pass(1, with: telegram, link)
        #expect(coordinator.speakingIn == second)
        await coordinator.speak(in: first)
        await pass(1, with: telegram, link)
        #expect(coordinator.speakingIn == first, "a choice by hand holds")
        #expect(try await store.meetings().count == 2)
    }

    @Test func aFailedStartIsShownAndLeavesNoMeeting() async throws {
        world.captureFails = true
        await pass(5, with: telegram)
        #expect(coordinator.failedApp == .telegram)
        #expect(coordinator.recordings.isEmpty)
        #expect(coordinator.questions.isEmpty)
        #expect(try await store.meetings().isEmpty)
        #expect(world.captures.count == 1, "one call, one attempt")
    }

    @Test func quittingCompletesEverything() async throws {
        await pass(5, with: telegram, link)
        await coordinator.stopAll()
        #expect(try await store.meetings().map(\.status) == [.completed, .completed])
        #expect(try await store.meetings().allSatisfy { !$0.wasInterrupted && $0.endedAt != nil })
    }

    @Test func ignoredAppsAreNotNoticedButCanBeRecorded() async throws {
        settings.ignoredApps = [.telegram]
        await pass(5, with: telegram)
        #expect(coordinator.recordings.isEmpty)
        #expect(coordinator.apps == [telegram])
        await coordinator.startByHand(telegram)
        #expect(coordinator.recordings.count == 1)
    }

    @Test func otherAppsFollowTheSetting() async throws {
        settings.otherApps = .automatic
        settings.silence = 30
        await pass(5, with: telegram)
        #expect(coordinator.questions.isEmpty)
        #expect(coordinator.recordings.map(\.isDraft) == [false])
        #expect(coordinator.levels.values.first?.app == [0.2])
        await pass(32, with: .fake(.telegram))
        #expect(coordinator.recordings.isEmpty)
        #expect(coordinator.levels.isEmpty)
    }

    @Test func theTapFollowsTheAppsProcesses() async throws {
        await pass(1, with: telegram)
        await pass(0.5, with: .fake(.telegram, microphone: true, sound: true, processes: [1, 7]))
        #expect(await world.captures.first?.log.last == "follow [1, 7]")
    }
}
