import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import ShowMyMeet

@MainActor
struct ModelDownloadTests {
    private let library: TemporaryLibrary
    private let models: ModelChoice
    private let model: CatalogueModel
    private let content: Data
    private let fetcher: Fetcher
    private var folder: URL { library.folder.appending(path: "Models") }

    init() throws {
        library = try TemporaryLibrary()
        let file = library.folder.appending(path: "source")
        try FakeOllama.write("qwen3", 1, to: file)
        content = try #require(FileManager.default.contents(atPath: file.path))
        fetcher = Fetcher(content)
        models = ModelChoice(defaults: try #require(UserDefaults(suiteName: library.folder.path))) { _ in
            FakeLanguageModel { _ in "да" }
        }
        model = CatalogueModel(
            id: "tiny", repository: "a/b", revision: "c", file: "Tiny.gguf", bytes: Int64(content.count),
            sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined())
    }

    private func download(free: Int64 = .max) -> ModelDownload {
        ModelDownload(folder: folder, models: models, fetcher: fetcher, catalogue: [model]) { _ in free }
    }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func aDownloadedModelIsUsedAtOnce() async throws {
        let download = download()
        #expect(download.states["tiny"] == .absent)
        download.start(model)
        #expect(download.isRunning)
        await download.wait(for: model)
        #expect(download.states["tiny"] == .ready)
        #expect(!download.isRunning)
        #expect(files() == ["Tiny.gguf"])
        #expect(models.selected?.name == "Tiny")
        #expect(download.isChosen(model))
        await models.waitForCheck()
        #expect(models.check == .works)
        #expect(self.download().states["tiny"] == .ready, "after a relaunch too")
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        await download.delete(model)
        #expect(files().isEmpty)
        #expect(download.states["tiny"] == .absent)
        #expect(models.place == nil, "there is nothing left to choose")
    }

    @Test func goesOnAfterABreakAndARelaunch() async throws {
        fetcher.plan.withLock { $0.stopsAfter = 400_000 }
        let first = download()
        first.start(model)
        await first.wait(for: model)
        #expect(first.states["tiny"] == .partial(400_000, .noConnection))
        #expect(files() == ["Tiny.gguf.part"])
        #expect(models.selected == nil, "a part is no model")

        fetcher.plan.withLock { $0.stopsAfter = nil }
        let second = download()
        #expect(second.states["tiny"] == .partial(400_000, nil))
        second.start(model)
        await second.wait(for: model)
        #expect(second.states["tiny"] == .ready)
        #expect(fetcher.offsets.withLock { $0 } == [0, 400_000])
    }

    @Test func canBeStoppedAndDeletedOnTheWay() async throws {
        fetcher.plan.withLock {
            $0.stopsAfter = 1000
            $0.hangs = true
        }
        let download = download()
        download.start(model)
        while download.states["tiny"] != .running(1000) {
            await Task.yield()
        }
        download.stop(model)
        await download.wait(for: model)
        #expect(download.states["tiny"] == .partial(1000, nil), "stopping is no failure")
        download.start(model)
        await download.delete(model)
        #expect(files().isEmpty)
        #expect(download.states["tiny"] == .absent)
    }

    @Test func aDamagedFileIsNotUsed() async throws {
        fetcher.plan.withLock { $0.content[500_000] ^= 1 }
        let download = download()
        download.start(model)
        await download.wait(for: model)
        #expect(download.states["tiny"] == .partial(0, .damaged))
        #expect(files().isEmpty)
        #expect(models.selected == nil)
    }

    @Test func doesNotFillTheDisk() async throws {
        let download = download(free: 900_000_000)
        download.start(model)
        await download.wait(for: model)
        #expect(download.states["tiny"] == .partial(0, .noSpace))
        #expect(fetcher.offsets.withLock { $0.isEmpty })
    }

    @Test func anotherChoiceStaysWhenAModelIsDeleted() async throws {
        let ollama = library.folder.appending(path: ".ollama")
        try FakeOllama.add("qwen3:4b", to: ollama)
        let download = download()
        download.start(model)
        await download.wait(for: model)
        models.choose(ollama)
        #expect(!download.isChosen(model))
        await download.delete(model)
        #expect(models.selected?.name == "qwen3:4b")
    }

    /// The process is in the app, starts and answers. It gets no work, so nothing goes over the network.
    @Test func theNetworkProcessAnswers() async throws {
        let url = library.folder.appending(path: "nothing")
        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        await #expect(throws: DownloadFailure.failed) {
            try await DownloadConnection().fetch(model, into: file, from: 0) { _ in }
        }
        let whole = try #require(CatalogueModel.all.first)
        try await DownloadConnection().fetch(whole, into: file, from: whole.bytes) { _ in }
        #expect(try file.seekToEnd() == 0)
    }
}

/// Gives what the test wants instead of the network process.
private final class Fetcher: ModelFetching {
    struct Plan {
        var content = Data()
        /// Gives this much and then the failure.
        var stopsAfter: Int?
        var failure = DownloadFailure.noConnection
        /// Waits there until it is cancelled.
        var hangs = false
    }

    let plan: Mutex<Plan>
    let offsets = Mutex<[Int64]>([])

    init(_ content: Data) { plan = Mutex(Plan(content: content)) }

    func fetch(
        _ model: CatalogueModel, into file: FileHandle, from offset: Int64,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        offsets.withLock { $0.append(offset) }
        let plan = plan.withLock { $0 }
        let end = plan.stopsAfter ?? plan.content.count
        try file.seek(toOffset: UInt64(offset))
        try file.write(contentsOf: plan.content[Int(offset)..<max(Int(offset), end)])
        progress(Int64(end))
        if plan.hangs {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1))
            }
            throw DownloadFailure.stopped
        }
        if plan.stopsAfter != nil {
            throw plan.failure
        }
    }
}
