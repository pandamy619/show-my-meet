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

    private final class World {
        var now = Date.start
    }

    private func save(_ view: some View, _ name: String, width: CGFloat, height: CGFloat? = nil) async throws {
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

    @Test func screens() async throws {
        let temporary = try TemporaryLibrary()
        let store = temporary.store
        let files = RecordingFiles(root: temporary.folder.appending(path: "Meetings"))
        let settings = AppSettings(defaults: try #require(UserDefaults(suiteName: temporary.folder.path)))
        settings.ignoredApps = [SourceApp(bundleID: "f", name: "FaceTime"), SourceApp(bundleID: "d", name: "Discord")]
        let library = LibraryModel(store: store, files: files)
        let transcripts = TranscriptionCenter(recognizer: nil, store: store, files: files)
        let zoom = SourceApp(bundleID: "us.zoom.xos", name: "Zoom")
        let calls = [zoom, .telegram].map { AudioApp.fake($0, microphone: true, sound: true) }
        let world = World()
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
        try await savePages(recorder, library, transcripts, meeting: meeting, projects: [project, empty])
        try await savePanels(recorder, library, settings, project: project)
    }

    private func savePages(
        _ recorder: RecordingCoordinator, _ library: LibraryModel, _ transcripts: TranscriptionCenter,
        meeting: Meeting, projects: [Project]
    ) async throws {
        try await save(
            MainWindow(recorder: recorder, transcripts: transcripts, library: library), "window", width: 1280,
            height: 820)
        try await save(
            MeetingPage(meeting: meeting, recorder: recorder, library: library, transcripts: transcripts).background(
                Color(.Theme.background)),
            "meeting", width: 1000, height: 720)
        for (page, name) in zip(projects, ["project", "empty"]) {
            try await save(
                ProjectPage(project: page, recorder: recorder, library: library, page: .constant(nil))
                    .foregroundStyle(Color(.Theme.textPrimary)).background(Color(.Theme.background)),
                name, width: 700, height: 600)
        }
    }

    private func savePanels(
        _ recorder: RecordingCoordinator, _ library: LibraryModel, _ settings: AppSettings, project: Project
    ) async throws {
        try await save(MenuBarPanel(recorder: recorder, library: library), "menu", width: 350)
        try await save(ProjectSettings(project: project, library: library), "project-settings", width: 620)
        for tab in SettingsWindow.Tab.allCases {
            try await save(
                SettingsWindow(recorder: recorder, library: library, settings: settings, tab: tab), "settings-\(tab)",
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
