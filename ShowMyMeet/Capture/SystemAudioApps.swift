import CoreAudio
import Darwin
import Foundation

/// The apps that have an audio connection open right now.
protocol AudioAppListing: Sendable {
    func current() async -> [AudioApp]
}

/// Reads the process list of Core Audio. An actor, so the reads stay off the main thread.
actor SystemAudioApps: AudioAppListing {
    private var descriptions: [String: SourceApp] = [:]

    func current() -> [AudioApp] {
        let processes = CoreAudioObject.objects(
            kAudioHardwarePropertyProcessObjectList, of: CoreAudioObject.system
        ).compactMap(Self.process)
        return AudioApp.grouped(processes, excluding: getpid(), describe: describe)
    }

    private static func process(_ object: AudioObjectID) -> AudioProcess? {
        guard let pid = CoreAudioObject.value(kAudioProcessPropertyPID, of: object, initial: pid_t(0)),
            let path = executablePath(of: pid)
        else {
            return nil
        }
        func flag(_ selector: AudioObjectPropertySelector) -> Bool {
            (CoreAudioObject.value(selector, of: object, initial: UInt32(0)) ?? 0) != 0
        }
        return AudioProcess(
            objectID: object, pid: pid, executablePath: path,
            usesMicrophone: flag(kAudioProcessPropertyIsRunningInput),
            playsSound: flag(kAudioProcessPropertyIsRunningOutput))
    }

    /// `NSRunningApplication` knows only some helper processes; this works for all of them, also in the sandbox.
    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else {
            return nil
        }
        return String(bytes: buffer.prefix(Int(length)), encoding: .utf8)
    }

    private func describe(_ path: String) -> SourceApp {
        if let known = descriptions[path] {
            return known
        }
        let url = URL(filePath: path)
        let source = SourceApp(
            bundleID: Bundle(url: url)?.bundleIdentifier ?? path, name: url.deletingPathExtension().lastPathComponent)
        descriptions[path] = source
        return source
    }
}
