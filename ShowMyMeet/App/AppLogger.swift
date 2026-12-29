import Foundation
import os

/// Log what happened and why, never what was said: no transcripts, no names of people, no meeting titles.
enum AppLogger {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.pandamy619.ShowMyMeet"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let capture = Logger(subsystem: subsystem, category: "capture")
    static let library = Logger(subsystem: subsystem, category: "library")
    static let language = Logger(subsystem: subsystem, category: "language")
}
