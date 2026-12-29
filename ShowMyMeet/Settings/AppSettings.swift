import Foundation
import Observation

/// The owner's settings. Saved at once, in `UserDefaults`; meetings and rules are in the library instead.
@MainActor
@Observable
final class AppSettings {
    static let silences = [30, 60, 120, 300]
    static let audioPeriods = [7, 14, 30, 90, 180]

    private enum Key {
        static let ignoredApps = "ignoredApps"
        static let otherApps = "otherAppsStartMode"
        static let hidesWindows = "hidesWindowsFromCapture"
        static let silence = "silenceSeconds"
        static let audioDays = "audioDays"
    }

    /// Apps whose calls are not noticed. They can still be recorded by hand.
    var ignoredApps: [SourceApp] {
        didSet { defaults.set(ignoredApps.map { [$0.bundleID, $0.name] }, forKey: Key.ignoredApps) }
    }
    /// What to do when a call begins in an app without a rule.
    var otherApps: StartMode {
        didSet { defaults.set(otherApps.rawValue, forKey: Key.otherApps) }
    }
    /// Seconds of silence in the app that end a meeting.
    var silence: Int {
        didSet { defaults.set(silence, forKey: Key.silence) }
    }

    /// Days after which the sound of a meeting is deleted. nil: never.
    var audioDays: Int? {
        didSet {
            defaults.set(audioDays, forKey: Key.audioDays)
            onAudioDaysChange(audioDays)
        }
    }

    /// Keep the app out of screen sharing and screenshots.
    var hidesWindows: Bool {
        didSet {
            defaults.set(hidesWindows, forKey: Key.hidesWindows)
            onHidesWindowsChange(hidesWindows)
        }
    }

    @ObservationIgnored var onHidesWindowsChange: (Bool) -> Void = { _ in }
    @ObservationIgnored var onAudioDaysChange: (Int?) -> Void = { _ in }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let ignored = defaults.array(forKey: Key.ignoredApps) as? [[String]] ?? []
        ignoredApps = ignored.filter { $0.count == 2 }.map { SourceApp(bundleID: $0[0], name: $0[1]) }
        otherApps = defaults.string(forKey: Key.otherApps).flatMap(StartMode.init) ?? .ask
        let saved = defaults.integer(forKey: Key.silence)
        hidesWindows = defaults.object(forKey: Key.hidesWindows) as? Bool ?? true
        let days = defaults.integer(forKey: Key.audioDays)
        audioDays = Self.audioPeriods.contains(days) ? days : nil
        silence = Self.silences.contains(saved) ? saved : 60
    }

    func ignores(_ app: SourceApp) -> Bool {
        ignoredApps.contains { $0.bundleID == app.bundleID }
    }
}
