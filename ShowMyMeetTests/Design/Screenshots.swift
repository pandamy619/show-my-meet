import AppKit
import SwiftUI
import Testing

@testable import ShowMyMeet

/// Pictures of the screens with made-up meetings, to compare with the design by eye. Not a check:
/// `TEST_RUNNER_SCREENSHOTS=1 make test` attaches them to build/Tests.xcresult.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SCREENSHOTS"] != nil), .serialized)
struct Screenshots {
    private struct Apps: AudioAppListing {
        let apps: [AudioApp]
        func current() async -> [AudioApp] { apps }
    }

    private struct Capture: MeetingCapturing {
        let seconds: Int
        func start() async throws {}
        func follow(_ processes: [UInt32]) async {}
        func setVolume(_ volume: Float) async {}
        func stop() async {}
        func levels() async -> MeetingLevels {
            let turns = (0..<seconds).map { ($0 / 40) % 4 == 1 }
            func level(_ index: Int, _ speaks: Bool, _ loud: Float) -> Float {
                speaks ? loud * (0.25 + 0.75 * abs(sin(Float(index * index) * 0.37))) : loud * 0.02
            }
            return MeetingLevels(
                microphone: turns.enumerated().map { level($0.offset, $0.element, 0.2) },
                app: turns.enumerated().map { level($0.offset, !$0.element, 0.02) })
        }
    }

    private static let phrases: [TranscriptLine] = [
        (Track.app, 1900.0, "По личному кабинету: вёрстка готова, остались платежи и проверка на staging."),
        (.app, 1918, "На staging пока старая версия API, поэтому оплату проверить нельзя."),
        (.microphone, 1940, "Новую версию выкатим сегодня вечером, миграция уже прошла ревью."),
        (.app, 1961, "Олег, тогда ты завтра прогонишь оплату?"),
        (.app, 1969, "Да, до обеда пришлю отчёт."),
    ].map { TranscriptLine(id: UUID(), track: $0, phrase: TranscriptPhrase(start: $1, end: $1 + 4, text: $2)) }

    /// What the screens show.
    struct Screens {
        let recorder: RecordingCoordinator
        let library: LibraryModel
        let transcripts: TranscriptionCenter
        let speakers: SpeakerCenter
        let summaries: SummaryCenter
        let player: VoicePlayer
        let settings: AppSettings
        let models: ModelChoice
        let download: ModelDownload
        let store: LibraryStore
        let files: RecordingFiles

        @MainActor
        func page(_ meeting: Meeting, _ tab: MeetingPage.Tab = .transcript, search: String = "") -> some View {
            MeetingPage(
                meeting: meeting, recorder: recorder, library: library, transcripts: transcripts, speakers: speakers,
                summaries: summaries, player: player, line: .constant(nil), tab: tab, typed: search
            )
            .foregroundStyle(Color(.Theme.textPrimary)).background(Color(.Theme.background))
        }
    }

    private final class World {
        var now = Date.start
    }

    func save(_ view: some View, _ name: String, width: CGFloat, height: CGFloat? = nil) async throws {
        for (theme, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let host = NSHostingView(rootView: view.environment(\.locale, Locale(identifier: "ru")))
            let size = NSSize(width: width, height: height ?? host.fittingSize.height)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            window.setContentSize(size)
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            Attachment.record(png, named: "\(name)-\(theme).png")
        }
    }

    private static func models(in folder: URL) throws -> ModelChoice {
        let models = ModelChoice(
            defaults: try #require(UserDefaults(suiteName: folder.path + "m")), memory: 36 << 30)
        let ollama = folder.appending(path: ".ollama")
        for (name, size) in [("qwen3:14b", 9_300), ("qwen3:4b", 2_500)] {
            try FakeOllama.add(name, megabytes: size, to: ollama)
        }
        models.choose(ollama)
        return models
    }

    /// One model stopped on the way.
    private static func download(_ models: ModelChoice, in folder: URL) throws -> ModelDownload {
        let folder = folder.appending(path: "Downloads")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appending(path: "\(CatalogueModel.all[0].file).part")
        try Data().write(to: part)
        let handle = try FileHandle(forWritingTo: part)
        try handle.truncate(atOffset: 3_200_000_000)
        try handle.close()
        return ModelDownload(folder: folder, models: models)
    }

    @Test func screens() async throws {
        let temporary = try TemporaryLibrary()
        let (store, world) = (temporary.store, World())
        let files = RecordingFiles(root: temporary.folder.appending(path: "Meetings"))
        let settings = AppSettings(defaults: try #require(UserDefaults(suiteName: temporary.folder.path)))
        settings.ignoredApps = ["FaceTime", "Discord"].map { SourceApp(bundleID: $0, name: $0) }
        let models = try Self.models(in: temporary.folder)
        let library = LibraryModel(store: store, files: files)
        let transcripts = TranscriptionCenter(recognizer: nil, store: store, files: files)
        let zoom = SourceApp(bundleID: "us.zoom.xos", name: "Zoom")
        let calls = [zoom, .telegram].map { AudioApp.fake($0, microphone: true, sound: true) }
        let speakers = SpeakerCenter(model: nil, store: store, files: files, transcripts: transcripts)
        let recorder = RecordingCoordinator(
            services: RecordingCoordinator.Services(
                apps: Apps(apps: calls), store: store, settings: settings, files: files,
                microphone: MicrophoneRouter(source: FakeSource()), transcripts: transcripts,
                makeCapture: { _, _ in Capture(seconds: 2052) },
                frontmostApp: { nil }, now: { world.now }))
        recorder.onLibraryChange = { await library.reload() }

        try await store.inbox(now: .start)
        let client = try await store.createProject(name: "Заказчик", now: .start)
        let work = try await store.createProject(name: "Работа", now: .start)
        try await store.setRule(zoom, projectID: client.id, startMode: .automatic)
        try await store.setRule(.link, projectID: work.id, startMode: .manual)
        for (index, title) in ["Первое знакомство", "Разбор вёрстки", "Нагрузка и отчёт"].enumerated() {
            let id = UUID()
            let date = Date.start.addingTimeInterval(Double(index - 5) * 200_000)
            try await store.addDraft(id, app: zoom, title: title, projectID: client.id, now: date)
            try await store.setStatus(.completed, of: id, endedAt: date.addingTimeInterval(2847))
        }
        await recorder.tick()
        world.now += 4
        await recorder.tick()
        world.now += 2048
        await recorder.tick()
        let live = try #require(library.meetings.first { $0.app == zoom && $0.status == .recording })
        await library.rename(live, to: "Запуск личного кабинета")
        let meeting = try #require(library.meetings.first { $0.id == live.id })
        let project = try #require(library.projects.first { $0.id == client.id })
        let empty = try #require(library.projects.first { $0.id == work.id })

        try await store.addPhrases(Self.phrases, to: meeting.id)
        await transcripts.load(meeting.id)
        let screens = Screens(
            recorder: recorder, library: library, transcripts: transcripts, speakers: speakers,
            summaries: SummaryCenter(store: store, models: models), player: VoicePlayer(files: files),
            settings: settings, models: models,
            download: try Self.download(models, in: temporary.folder), store: store, files: files)
        try await savePages(screens, meeting: meeting, projects: [project, empty])
        try await saveSpeakers(screens)
        try await savePanels(screens, project: project)
        try await saveSummary(screens, project: project)
    }

    /// Screen 11a: two voices known from an earlier meeting, one new, one that sounds like a known one.
    private func saveSpeakers(_ on: Screens) async throws {
        let (library, transcripts, speakers) = (on.library, on.transcripts, on.speakers)
        let (store, files) = (on.store, on.files)
        let ended = library.meetings.filter { $0.status == .completed }
        let (meeting, earlier) = (try #require(ended.first), try #require(ended.last))
        let (irina, oleg, new) = ([Float(1), 0, 0], [Float(0), 1, 0], [Float(0), 0, 1])
        let lines = Self.phrases.enumerated().map { index, line in
            index == 2 ? line : TranscriptLine(track: line.track, phrase: line.phrase)
        }.filter { $0.track == .app }
        try await store.setSpeakers(
            SpeakerLabels(lines, heard: .turns([irina, oleg, irina, oleg], at: lines), known: []), of: earlier.id)
        for (speaker, name) in zip(try await store.speakers(of: earlier.id), ["Ирина", "Олег"]) {
            try await store.nameSpeaker(speaker.id, name, remembersVoice: true)
        }
        await speakers.loadVoices()
        try files.prepare(meeting.id)
        try TrackFile.header.write(to: files.file(.app, of: meeting.id))
        try files.saveLevels(await Capture(seconds: 2847).levels(), of: meeting.id)
        let mine = Self.phrases.filter { $0.track == .microphone }.map {
            TranscriptLine(track: $0.track, phrase: $0.phrase)
        }
        try await store.addPhrases(mine, to: meeting.id)
        try await store.setSpeakers(
            SpeakerLabels(
                lines.map { TranscriptLine(track: $0.track, phrase: $0.phrase) },
                heard: .turns([irina, oleg, new, [0, 0.75, 0.66]], at: lines), known: speakers.voices),
            of: meeting.id)
        await transcripts.load(meeting.id)
        await speakers.load(meeting.id)
        for (name, width) in [("speakers", 1000.0), ("speakers-narrow", 700)] {
            try await save(
                on.page(meeting),
                name, width: width, height: 760)
        }
        try await save(on.page(meeting, search: "оплата"), "search", width: 1000, height: 760)
        try await save(on.page(meeting, search: "оплата"), "search-narrow", width: 600, height: 760)
        try await store.setAudioLimit(5 * AudioLimitSheet.gigabyte, of: [try #require(meeting.projectID)])
        await library.reload()
        try await save(
            AudioLimitSheet(library: library, chosen: Set(library.projects.filter { !$0.isInbox }.map(\.id))),
            "audio-limit", width: 460)
        let shown = speakers.speakers[meeting.id] ?? []
        for (name, speaker) in [
            ("selected", shown.last { $0.name.isEmpty }), ("named", shown.first { !$0.name.isEmpty }),
        ] {
            try await save(
                SpeakerPanel(
                    meeting: meeting, project: "Заказчик", lines: transcripts.lines[meeting.id] ?? [],
                    speakers: speakers, player: on.player, selected: .constant(speaker?.id)), "speaker-\(name)",
                width: 320, height: 600)
        }
    }

    private func savePages(_ on: Screens, meeting: Meeting, projects: [Project]) async throws {
        let (recorder, library, speakers, player) = (on.recorder, on.library, on.speakers, on.player)
        try await save(
            MainWindow(
                recorder: recorder, transcripts: on.transcripts, speakers: speakers,
                summaries: on.summaries, player: player, library: library),
            "window", width: 1280, height: 820)
        try await save(
            on.page(meeting),
            "meeting", width: 1000, height: 720)
        for (page, name) in zip(projects, ["project", "empty"]) {
            try await save(
                ProjectPage(
                    project: page, recorder: recorder, library: library, speakers: speakers, player: player,
                    page: .constant(nil)
                )
                .foregroundStyle(Color(.Theme.textPrimary)).background(Color(.Theme.background)),
                name, width: 700, height: 600)
        }
    }

    private func savePanels(_ on: Screens, project: Project) async throws {
        let (recorder, library, speakers, player) = (on.recorder, on.library, on.speakers, on.player)
        let settings = on.settings
        if let last = recorder.recordings.last {
            await recorder.setVolume(0.35, of: last.id)
        }
        try await save(MenuBarPanel(recorder: recorder, library: library), "menu", width: 350)
        try await save(
            ProjectSettings(project: project, library: library, speakers: speakers, player: player),
            "project-settings", width: 620)
        for tab in SettingsWindow.Tab.allCases {
            try await save(
                SettingsWindow(
                    recorder: recorder, library: library, settings: settings, models: on.models,
                    download: on.download, tab: tab),
                "settings-\(tab)",
                width: 860, height: 620)
        }
        let icons = [
            StatusImage.State(), StatusImage.State(recordings: 1, time: "34:12"),
            StatusImage.State(recordings: 2, time: "34:12", hasQuestion: true),
        ]
        try await save(
            VStack(alignment: .leading) { ForEach(0..<3) { Image(nsImage: StatusImage.image(icons[$0])) } }.padding()
                .background(Color(.Theme.background)), "icons", width: 160)
    }
}
