import Foundation
import Testing

@testable import ShowMyMeet

@MainActor
struct AppSettingsTests {
    @Test func settingsAreSavedAtOnce() throws {
        let name = "settings-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.silence == 60)
        #expect(settings.otherApps == .ask)
        #expect(settings.hidesWindows, "hidden until the owner says otherwise")
        settings.hidesWindows = false
        settings.silence = 120
        settings.otherApps = .manual
        settings.ignoredApps = [.telegram]
        let again = AppSettings(defaults: defaults)
        #expect(again.silence == 120)
        #expect(!again.hidesWindows)
        #expect(again.otherApps == .manual)
        #expect(again.ignores(.telegram))
        #expect(!again.ignores(.link))
        defaults.set(-5, forKey: "silenceSeconds")
        #expect(AppSettings(defaults: defaults).silence == 60)
    }
}
