import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) lazy var container = Self.makeContainer()
    private var running: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let container else {
            return
        }
        running = Task { await container.run() }
    }

    /// Recordings are closed before the app quits, so no meeting ends as interrupted.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let container, !container.recorder.recordings.isEmpty || !container.recorder.questions.isEmpty else {
            return .terminateNow
        }
        running?.cancel()
        Task {
            await container.recorder.stopAll()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private static func makeContainer() -> AppContainer? {
        // Unit tests run inside the app: they must not open the owner's library or watch their calls.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return nil
        }
        do {
            return try AppContainer()
        } catch {
            AppLogger.library.fault("Cannot open the library: \(String(describing: error), privacy: .private)")
            return nil
        }
    }
}
