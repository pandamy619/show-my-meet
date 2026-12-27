import AppKit
import Testing

@testable import ShowMyMeet

@MainActor
struct WindowPrivacyTests {
    @Test func hidingIsImmediateAndNeverUndoneOnAnOpenWindow() {
        func window() -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            return window
        }
        let first = window()
        let privacy = WindowPrivacy(hidesWindows: true)
        #expect(first.sharingType == .none)
        // A window made later, such as a sheet or a menu.
        let second = window()
        NotificationCenter.default.post(name: NSApplication.didUpdateNotification, object: NSApp)
        #expect(second.sharingType == .none)
        // Turned off: hidden windows stay hidden, new ones are ordinary.
        privacy.hidesWindows = false
        let third = window()
        NotificationCenter.default.post(name: NSApplication.didUpdateNotification, object: NSApp)
        #expect(first.sharingType == .none)
        #expect(third.sharingType == .readOnly)
        // Turned on again: everything is hidden at once.
        privacy.hidesWindows = true
        #expect([first, second, third].allSatisfy { $0.sharingType == .none })
        third.close()
        first.close()
        second.close()
    }
}
