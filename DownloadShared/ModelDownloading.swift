import Foundation

/// What the app may ask of the network process (`ModelDownloader.xpc`). Nothing about meetings can be said with it.
@objc protocol ModelDownloading {
    /// - Parameters:
    ///   - model: `CatalogueModel.id`.
    ///   - file: the only place the process can write to.
    ///   - offset: how much of the model is in the file already.
    ///   - reply: nil when all of the model is in the file, else `DownloadFailure.rawValue`.
    func download(
        _ model: String, into file: FileHandle, from offset: Int64, reply: @escaping @Sendable (String?) -> Void)
    /// Stops the download, which then replies.
    func stop()
}

/// What the network process tells the app on the way.
@objc protocol DownloadWatching {
    /// - Parameter bytes: how much of the model is in the file now.
    func received(_ bytes: Int64)
}

enum DownloadFailure: String, Error {
    /// No network, or the server does not answer.
    case noConnection
    /// The server does not give the file, or gives another one.
    case refused
    case noSpace
    /// The whole file is there, but it is not the model.
    case damaged
    /// Stopped by the owner.
    case stopped
    /// Everything else, a crash of the network process included.
    case failed
}
