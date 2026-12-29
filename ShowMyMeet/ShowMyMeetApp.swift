import SwiftUI

@main
struct ShowMyMeetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            if let container = delegate.container {
                MenuBarPanel(recorder: container.recorder, library: container.library)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Your meetings cannot be opened. Nothing was changed.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.regular)
                }
                .padding(16).frame(width: 350, alignment: .leading)
            }
        } label: {
            MenuBarIcon(recorder: delegate.container?.recorder)
        }
        .menuBarExtraStyle(.window)

        Window("Show My Meet", id: MainWindow.id) {
            if let container = delegate.container {
                MainWindow(
                    recorder: container.recorder, transcripts: container.transcripts, speakers: container.speakers,
                    summaries: container.summaries, player: container.player, library: container.library)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            if let container = delegate.container {
                SettingsWindow(
                    recorder: container.recorder, library: container.library, settings: container.settings,
                    models: container.models, download: container.download)
            }
        }
    }
}
