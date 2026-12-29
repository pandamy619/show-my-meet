import Foundation

#if TESTS
    @testable import ShowMyMeet
#endif

/// Writes one file from the network to a file on disk as it comes, from where it stopped the last time. Runs in the
/// network process only.
final class Download: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let pause: TimeInterval = 0.25

    private let url: URL
    private let bytes: Int64
    private let file: FileHandle
    private let progress: @Sendable (Int64) -> Void
    private let done: @Sendable (DownloadFailure?) -> Void
    /// Stands in for the network in tests.
    private let network: AnyClass?
    private let queue = OperationQueue()
    // Used on `queue` only, one call at a time.
    private var position: Int64
    private var session: URLSession?
    private var failure: DownloadFailure?
    private var lastReport = Date.distantPast

    /// - Parameters:
    ///   - bytes: how long the whole file is.
    ///   - offset: how much of it is in `file` already.
    init(
        _ url: URL, bytes: Int64, into file: FileHandle, from offset: Int64,
        network: AnyClass? = nil,
        progress: @escaping @Sendable (Int64) -> Void, done: @escaping @Sendable (DownloadFailure?) -> Void
    ) {
        self.url = url
        self.bytes = bytes
        self.file = file
        self.network = network
        self.progress = progress
        self.done = done
        position = offset
        queue.maxConcurrentOperationCount = 1
    }

    func start() {
        queue.addOperation { [self] in
            guard CatalogueModel.isAllowed(url) else {
                done(.refused)
                return
            }
            guard position < bytes else {
                done(nil)
                return
            }
            // Leaves nothing behind and says nothing about the owner: no cookies, no cache, no accounts.
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.timeoutIntervalForRequest = 60
            if let network {
                configuration.protocolClasses = [network]
            }
            configuration.timeoutIntervalForResource = 7 * 24 * 3600
            var request = URLRequest(url: url)
            request.setValue("ShowMyMeet", forHTTPHeaderField: "User-Agent")
            // The server must not pack it, or the places in the file would not fit.
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if position > 0 {
                request.setValue("bytes=\(position)-", forHTTPHeaderField: "Range")
            }
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
            self.session = session
            session.dataTask(with: request).resume()
        }
    }

    func stop() {
        queue.addOperation { [self] in
            fail(.stopped)
        }
    }

    private func fail(_ reason: DownloadFailure) {
        failure = failure ?? reason
        session?.invalidateAndCancel()
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard CatalogueModel.isAllowed(request.url) else {
            fail(.refused)
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let response = response as? HTTPURLResponse
        do {
            switch response?.statusCode {
            case 206
            where response?.value(forHTTPHeaderField: "Content-Range") == "bytes \(position)-\(bytes - 1)/\(bytes)":
                try file.seek(toOffset: UInt64(position))
            case 200 where response?.expectedContentLength == bytes:
                // The server gives the file only from its beginning.
                position = 0
                try file.truncate(atOffset: 0)
            default:
                fail(.refused)
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        } catch {
            fail(.failed)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else {
            return
        }
        guard position + Int64(data.count) <= bytes else {
            fail(.refused)
            return
        }
        do {
            try file.write(contentsOf: data)
        } catch {
            fail(Self.isOutOfSpace(error) ? .noSpace : .failed)
            return
        }
        position += Int64(data.count)
        if Date().timeIntervalSince(lastReport) > Self.pause {
            lastReport = Date()
            progress(position)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        session.finishTasksAndInvalidate()
        self.session = nil
        progress(position)
        done(failure ?? (error != nil || position < bytes ? .noConnection : nil))
    }

    private static func isOutOfSpace(_ error: any Error) -> Bool {
        let error = error as NSError
        let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError
        return [error, cause].contains {
            ($0?.domain == NSPOSIXErrorDomain && $0?.code == Int(ENOSPC))
                || ($0?.domain == NSCocoaErrorDomain && $0?.code == NSFileWriteOutOfSpaceError)
        }
    }
}
