import Foundation

/// One process known to Core Audio.
struct AudioProcess: Sendable, Equatable {
    let objectID: UInt32
    let pid: Int32
    let executablePath: String
    let usesMicrophone: Bool
    let playsSound: Bool
}

/// An app as the owner knows it, with all of its audio processes: helpers of Zoom, Teams or a browser play the sound,
/// but they live inside the app's own bundle.
struct AudioApp: Sendable, Equatable, Identifiable {
    /// Path of the outermost `.app`.
    let id: String
    let source: SourceApp
    let processes: [UInt32]
    let usesMicrophone: Bool
    let playsSound: Bool

    static func bundlePath(ofExecutable path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let index = parts.firstIndex(where: { $0.hasSuffix(".app") }) else {
            return nil
        }
        return "/" + parts[...index].joined(separator: "/")
    }

    /// Groups processes by app, by name. Agents of the system stay out unless they play or record right now.
    static func grouped(
        _ processes: [AudioProcess], excluding ownPID: Int32, describe: (String) -> SourceApp
    ) -> [AudioApp] {
        let known = processes.filter { $0.pid != ownPID }
        let groups = Dictionary(grouping: known) { bundlePath(ofExecutable: $0.executablePath) }
        let apps = groups.compactMap { path, members -> AudioApp? in
            guard let path else {
                return nil
            }
            let microphone = members.contains(where: \.usesMicrophone)
            let sound = members.contains(where: \.playsSound)
            guard microphone || sound || !path.hasPrefix("/System/Library/") else {
                return nil
            }
            return AudioApp(
                id: path, source: describe(path), processes: members.map(\.objectID).sorted(),
                usesMicrophone: microphone, playsSound: sound)
        }
        return apps.sorted { ($0.source.name.lowercased(), $0.id) < ($1.source.name.lowercased(), $1.id) }
    }
}
