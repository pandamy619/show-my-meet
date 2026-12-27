import Foundation
import SQLite3

/// The database file under SwiftData.
enum LibraryFile {
    struct Failure: Error {
        let code: Int32
    }

    /// Removes what was deleted from the file itself. SQLite leaves deleted data in free pages and in its log until
    /// something else is written there, and SwiftData has no way to ask for more.
    static func eraseDeleted(at url: URL) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try check(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil))
        try check(sqlite3_busy_timeout(database, 2000))
        // Writes the file anew without free pages, then moves the log into it and empties the log.
        try check(sqlite3_exec(database, "VACUUM", nil, nil, nil))
        try check(sqlite3_wal_checkpoint_v2(database, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil))
    }

    private static func check(_ code: Int32) throws {
        guard code == SQLITE_OK else {
            throw Failure(code: code)
        }
    }
}
