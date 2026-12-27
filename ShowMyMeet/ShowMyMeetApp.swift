import SwiftUI

@main
struct ShowMyMeetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            if let container = delegate.container {
                MenuBarMenu(recorder: container.recorder, library: container.library)
            } else {
                Text("Your meetings cannot be opened. Nothing was changed.")
                Button("Quit Show My Meet") { NSApp.terminate(nil) }
            }
        } label: {
            MenuBarIcon(recorder: delegate.container?.recorder)
        }

        Window("Show My Meet", id: MainWindow.id) {
            if let container = delegate.container {
                MainWindow(recorder: container.recorder, library: container.library)
            }
        }
        .defaultSize(width: 860, height: 560)
        .defaultLaunchBehavior(.suppressed)
    }
}
