import Foundation
import Synchronization

/// Gets a model from the network into a file. The app itself has no network access.
protocol ModelFetching: Sendable {
    /// - Parameters:
    ///   - offset: how much of the model is in the file already.
    ///   - progress: gets how much is there now.
    /// - Throws: `DownloadFailure`; `.stopped` when the task was cancelled.
    func fetch(
        _ model: CatalogueModel, into file: FileHandle, from offset: Int64,
        progress: @escaping @Sendable (Int64) -> Void) async throws
}

/// Asks the network process inside the app (`ModelDownloader.xpc`), which starts for this and ends with it. The one
/// file that may talk to another process (scripts/check_security.py).
struct DownloadConnection: ModelFetching {
    /// Of the process, inside the app.
    static var serviceName: String { "\(Bundle.main.bundleIdentifier ?? "").ModelDownloader" }

    func fetch(
        _ model: CatalogueModel, into file: FileHandle, from offset: Int64,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let call = Call(NSXPCConnection(serviceName: Self.serviceName), progress: progress)
        let failure = await withTaskCancellationHandler {
            await call.download(model.id, into: file, from: offset)
        } onCancel: {
            call.stop()
        }
        if let failure {
            throw failure
        }
    }

    private final class Call: NSObject, DownloadWatching, @unchecked Sendable {
        // `NSXPCConnection` is made to be used from any thread.
        private let connection: NSXPCConnection
        private let progress: @Sendable (Int64) -> Void
        private let answer = Mutex<CheckedContinuation<DownloadFailure?, Never>?>(nil)

        init(_ connection: NSXPCConnection, progress: @escaping @Sendable (Int64) -> Void) {
            self.connection = connection
            self.progress = progress
        }

        func download(_ model: String, into file: FileHandle, from offset: Int64) async -> DownloadFailure? {
            connection.remoteObjectInterface = NSXPCInterface(with: ModelDownloading.self)
            connection.exportedInterface = NSXPCInterface(with: DownloadWatching.self)
            connection.exportedObject = self
            connection.interruptionHandler = { [weak self] in self?.finish(.failed) }
            connection.invalidationHandler = { [weak self] in self?.finish(.failed) }
            connection.resume()
            let failure = await withCheckedContinuation { continuation in
                answer.withLock { $0 = continuation }
                let service = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in self?.finish(.failed) }
                guard !Task.isCancelled, let service = service as? any ModelDownloading else {
                    finish(Task.isCancelled ? .stopped : .failed)
                    return
                }
                service.download(model, into: file, from: offset) { [weak self] failure in
                    self?.finish(failure.map { DownloadFailure(rawValue: $0) ?? .failed })
                }
            }
            connection.invalidate()
            return failure
        }

        /// The process then answers the download, when it has written its last byte.
        func stop() {
            (connection.remoteObjectProxy as? any ModelDownloading)?.stop()
        }

        func received(_ bytes: Int64) {
            progress(bytes)
        }

        private func finish(_ failure: DownloadFailure?) {
            answer.withLock { answer in
                defer { answer = nil }
                return answer
            }?.resume(returning: failure)
        }
    }
}
