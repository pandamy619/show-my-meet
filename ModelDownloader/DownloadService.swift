import Foundation
import Synchronization

/// Does what one connection of the app asks for: one download at a time.
final class DownloadService: NSObject, ModelDownloading, Sendable {
    private let app: @Sendable (Int64) -> Void
    private let current = Mutex<Download?>(nil)

    init(_ connection: NSXPCConnection) {
        // The connection keeps this object, so not the other way round. It is made to be used from any thread.
        nonisolated(unsafe) weak let connection = connection
        app = { bytes in (connection?.remoteObjectProxy as? any DownloadWatching)?.received(bytes) }
    }

    func download(
        _ model: String, into file: FileHandle, from offset: Int64, reply: @escaping @Sendable (String?) -> Void
    ) {
        guard let model = CatalogueModel.all.first(where: { $0.id == model }), let url = model.url,
            offset >= 0, offset <= model.bytes
        else {
            reply(DownloadFailure.failed.rawValue)
            return
        }
        let download = Download(url, bytes: model.bytes, into: file, from: offset, progress: app) { failure in
            reply(failure?.rawValue)
        }
        let old = current.withLock { current in
            defer { current = download }
            return current
        }
        old?.stop()
        download.start()
    }

    func stop() {
        current.withLock { $0 }?.stop()
    }
}
