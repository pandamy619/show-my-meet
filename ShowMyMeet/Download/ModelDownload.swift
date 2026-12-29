import CryptoKit
import Foundation
import Observation

/// The models the owner downloads with a button. They lie in the app's container. A download can be stopped and goes on
/// from there, also after a relaunch; a model counts only when every byte of it is right.
@MainActor
@Observable
final class ModelDownload {
    enum State: Equatable {
        case absent
        /// Stopped or broken off on the way; what is there is kept.
        case partial(Int64, DownloadFailure?)
        case running(Int64)
        /// All is there and is compared with the checksum.
        case checking
        case ready
    }

    private(set) var states: [String: State] = [:]
    /// Of the download that runs, nil until it is known.
    private(set) var bytesPerSecond: Double?

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let models: ModelChoice
    @ObservationIgnored private let fetcher: any ModelFetching
    @ObservationIgnored private let catalogue: [CatalogueModel]
    @ObservationIgnored private let freeSpace: @Sendable (URL) -> Int64
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var measured: (time: ContinuousClock.Instant, bytes: Int64)?

    init(
        folder: URL, models: ModelChoice, fetcher: any ModelFetching = DownloadConnection(),
        catalogue: [CatalogueModel] = CatalogueModel.all,
        freeSpace: @escaping @Sendable (URL) -> Int64 = ModelDownload.freeSpace
    ) {
        self.folder = folder
        self.models = models
        self.fetcher = fetcher
        self.catalogue = catalogue
        self.freeSpace = freeSpace
        for model in catalogue {
            states[model.id] = saved(model)
        }
    }

    var isRunning: Bool { !tasks.isEmpty }

    /// Downloads a model, from where it stopped the last time, and chooses it when it is there.
    func start(_ model: CatalogueModel) {
        guard tasks[model.id] == nil, states[model.id] != .ready else {
            return
        }
        measured = nil
        bytesPerSecond = nil
        states[model.id] = .running(size(of: part(model)))
        tasks[model.id] = Task {
            // Hours without a click must not let the Mac fall asleep.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated], reason: "Downloading a language model")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                try await download(model)
                states[model.id] = .ready
                choose(model)
            } catch {
                let failure = error as? DownloadFailure ?? .failed
                if failure != .stopped {
                    AppLogger.language.error("The download failed: \(failure.rawValue, privacy: .public)")
                }
                if failure == .damaged {
                    try? FileManager.default.removeItem(at: part(model))
                }
                let size = size(of: part(model))
                states[model.id] = .partial(size, failure == .stopped ? nil : failure)
            }
            tasks[model.id] = nil
        }
    }

    /// What is there stays.
    func stop(_ model: CatalogueModel) {
        tasks[model.id]?.cancel()
    }

    /// Deletes a downloaded model, or the part of it that is there.
    func delete(_ model: CatalogueModel) async {
        stop(model)
        await tasks[model.id]?.value
        for file in [part(model), file(model)] where FileManager.default.fileExists(atPath: file.path) {
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                AppLogger.language.error("Cannot delete a model: \(String(describing: error), privacy: .private)")
            }
        }
        states[model.id] = saved(model)
        if models.place?.standardizedFileURL.path == folder.standardizedFileURL.path {
            models.refresh()
            if models.models.isEmpty {
                models.forget()
            } else if models.selected == nil {
                models.select(ModelFolder.best(of: models.models, memory: models.memory))
            }
        }
    }

    /// Whether the app uses this model now.
    func isChosen(_ model: CatalogueModel) -> Bool {
        models.selected?.file.standardizedFileURL.path == file(model).standardizedFileURL.path
    }

    /// Uses a downloaded model.
    func choose(_ model: CatalogueModel) {
        models.choose(folder)
        let name = file(model).deletingPathExtension().lastPathComponent
        models.select(models.models.first { $0.name == name } ?? models.selected)
        models.tryOut()
    }

    /// For tests: until the download ends.
    func wait(for model: CatalogueModel) async {
        await tasks[model.id]?.value
    }

    // MARK: Work

    private func download(_ model: CatalogueModel) async throws {
        let part = part(model)
        try prepare(part)
        let file = try FileHandle(forWritingTo: part)
        defer { try? file.close() }
        var offset = Int64(try file.seekToEnd())
        if offset > model.bytes {
            // Not from this model.
            try file.truncate(atOffset: 0)
            offset = 0
        }
        guard freeSpace(folder) > model.bytes - offset + Self.reserve else {
            throw DownloadFailure.noSpace
        }
        if offset < model.bytes {
            try await fetcher.fetch(model, into: file, from: offset) { [weak self] bytes in
                Task { @MainActor in self?.show(bytes, of: model) }
            }
        }
        try file.synchronize()
        states[model.id] = .checking
        guard try await Self.checksum(of: part) == model.sha256 else {
            throw Task.isCancelled ? DownloadFailure.stopped : .damaged
        }
        try FileManager.default.moveItem(at: part, to: self.file(model))
    }

    /// Room for everything else on the disk.
    private static let reserve: Int64 = 1_000_000_000

    private func prepare(_ part: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A model can be downloaded again, so it need not be in backups.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        if !FileManager.default.fileExists(atPath: part.path) {
            guard FileManager.default.createFile(atPath: part.path, contents: nil) else {
                throw DownloadFailure.failed
            }
        }
    }

    private func show(_ bytes: Int64, of model: CatalogueModel) {
        guard case .running = states[model.id] else {
            return
        }
        states[model.id] = .running(bytes)
        let now = ContinuousClock.now
        guard let last = measured else {
            measured = (now, bytes)
            return
        }
        let seconds = last.time.duration(to: now) / .seconds(1)
        if seconds >= 2 {
            let speed = Double(bytes - last.bytes) / seconds
            bytesPerSecond = bytesPerSecond.map { $0 * 0.7 + speed * 0.3 } ?? speed
            measured = (now, bytes)
        }
    }

    @concurrent
    private static func checksum(of file: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 8 << 20), !data.isEmpty {
            if Task.isCancelled {
                throw DownloadFailure.stopped
            }
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func freeSpace(at folder: URL) -> Int64 {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    private func file(_ model: CatalogueModel) -> URL { folder.appending(path: model.file) }
    private func part(_ model: CatalogueModel) -> URL { folder.appending(path: "\(model.file).part") }

    private func size(of file: URL) -> Int64 {
        Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    private func saved(_ model: CatalogueModel) -> State {
        if size(of: file(model)) == model.bytes {
            return .ready
        }
        let part = size(of: part(model))
        return part > 0 ? .partial(part, nil) : .absent
    }
}
