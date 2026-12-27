import Foundation

@testable import ShowMyMeet

/// A store in its own folder, deleted when the test ends.
final class TemporaryLibrary {
    let folder: URL
    let store: LibraryStore

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = LibraryStore(modelContainer: try LibraryStore.makeContainer(at: folder.appending(path: "a.store")))
    }

    /// The same files read by a new store, as after a relaunch.
    func reopened() throws -> LibraryStore {
        LibraryStore(modelContainer: try LibraryStore.makeContainer(at: folder.appending(path: "a.store")))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}

extension Date {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
}

extension SourceApp {
    static let telegram = SourceApp(bundleID: "ru.keepcoder.Telegram", name: "Telegram")
    static let link = SourceApp(bundleID: "ru.mts.link", name: "МТС Линк")
}
