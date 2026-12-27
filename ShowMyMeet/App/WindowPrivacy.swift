import AppKit

/// Asks macOS to leave the app's windows out of screen sharing, recordings and screenshots.
///
/// - macOS offers no guarantee: ScreenCaptureKit on macOS 15 and later may capture such windows all the same, and there
///   is no other public way. Settings say so.
/// - A hidden window is never shown again: on macOS 27.0 a window that went from `.none` to `.readOnly` cannot go back,
///   while AppKit still answers `.none`. So turning the setting on works at once, and turning it off shows only windows
///   made later. After a restart all are new.
@MainActor
final class WindowPrivacy {
    var hidesWindows: Bool {
        didSet { apply() }
    }

    private var observer: (any NSObjectProtocol)?

    init(hidesWindows: Bool) {
        self.hidesWindows = hidesWindows
        // SwiftUI makes windows, sheets, menus and alerts when it likes. AppKit posts this before it draws them.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didUpdateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
        apply()
    }

    isolated deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }

    private func apply() {
        guard hidesWindows else {
            return
        }
        for window in NSApp.windows where window.sharingType != .none {
            window.sharingType = .none
        }
    }
}
