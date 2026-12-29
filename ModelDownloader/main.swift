import Foundation

/// The only part of Show My Meet with access to the network. It runs in a sandbox of its own, cannot read any file of
/// the app and ends when the app does not need it.
final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let service = DownloadService(connection)
        connection.exportedInterface = NSXPCInterface(with: ModelDownloading.self)
        connection.exportedObject = service
        connection.remoteObjectInterface = NSXPCInterface(with: DownloadWatching.self)
        connection.invalidationHandler = { [weak service] in service?.stop() }
        connection.interruptionHandler = { [weak service] in service?.stop() }
        connection.resume()
        return true
    }
}

let delegate = ServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
