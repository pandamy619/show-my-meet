import Foundation
import Synchronization
import Testing

@testable import ShowMyMeet

@MainActor
struct ModelChoiceTests {
    private final class Folder {
        let url = FileManager.default.temporaryDirectory.appending(path: "models-\(UUID().uuidString)")
        let defaults: UserDefaults

        init() throws {
            defaults = try #require(UserDefaults(suiteName: url.path))
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private static let memory: UInt64 = 36 << 30

    private let folder: Folder

    init() throws {
        folder = try Folder()
    }

    private func choice(_ model: FakeLanguageModel = FakeLanguageModel()) -> ModelChoice {
        ModelChoice(defaults: folder.defaults, memory: Self.memory) { _ in model }
    }

    @Test func findsTheModelsOfOllama() throws {
        let ollama = folder.url.appending(path: ".ollama")
        try FakeOllama.add("qwen3:14b", megabytes: 9300, to: ollama)
        try FakeOllama.add("someone/fine:latest", to: ollama)
        try FakeOllama.add("bge-m3:latest", kind: "bert", to: ollama)
        for place in [ollama, ollama.appending(path: "models")] {
            let found = ModelFolder.models(at: place)
            #expect(found.map(\.name) == ["qwen3:14b", "someone/fine:latest"])
            #expect(found.first?.bytes == 9_300_000_000)
        }
    }

    @Test func findsFilesInFoldersAndAlone() throws {
        let deep = folder.url.appending(path: "lmstudio/qwen")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try FakeOllama.write("qwen3", 1, to: deep.appending(path: "Qwen3-8B-Q4.gguf"))
        try FakeOllama.write("clip", 1, to: deep.appending(path: "mmproj.gguf"))
        try Data("text".utf8).write(to: deep.appending(path: "readme.gguf"))
        #expect(ModelFolder.models(at: folder.url).map(\.name) == ["Qwen3-8B-Q4"])
        #expect(ModelFolder.models(at: deep.appending(path: "Qwen3-8B-Q4.gguf")).map(\.name) == ["Qwen3-8B-Q4"])
        #expect(ModelFolder.models(at: deep.appending(path: "readme.gguf")).isEmpty)
        #expect(ModelFolder.models(at: folder.url.appending(path: "nowhere")).isEmpty)
    }

    @Test func beginsWithTheLargestModelThatFits() throws {
        func model(_ name: String, _ gigabytes: Int64) -> FoundModel {
            FoundModel(name: name, file: folder.url, bytes: gigabytes * 1_000_000_000)
        }
        let all = [model("a", 2), model("b", 9), model("c", 24)]
        #expect(ModelFolder.best(of: all, memory: Self.memory)?.name == "b")
        #expect(ModelFolder.best(of: [all[2]], memory: Self.memory)?.name == "c")
        #expect(ModelFolder.isTooLarge(all[2], memory: Self.memory))
        #expect(!ModelFolder.isTooLarge(all[1], memory: Self.memory))
        #expect(ModelFolder.best(of: [], memory: Self.memory) == nil)
    }

    @Test func theChoiceCanBeChangedAtAnyTimeAndOutlivesTheApp() throws {
        try FakeOllama.add("qwen3:14b", megabytes: 9300, to: folder.url)
        try FakeOllama.add("qwen3:4b", megabytes: 2500, to: folder.url)
        let models = choice()
        #expect(models.model() == nil)
        #expect(!models.isReady)
        var changes = 0
        models.onChange = { changes += 1 }
        models.choose(folder.url)
        #expect(models.selected?.name == "qwen3:14b")
        #expect(models.isReady)
        models.select(models.models.last)
        #expect(models.selected?.name == "qwen3:4b")
        #expect(changes == 2)

        let again = choice()
        #expect(again.place?.resolvingSymlinksInPath().path == folder.url.resolvingSymlinksInPath().path)
        #expect(again.selected?.name == "qwen3:4b")
        again.forget()
        #expect(choice().place == nil)
        #expect(again.model() == nil)
    }

    @Test func aPlaceWithoutModelsChangesNothing() throws {
        try FakeOllama.add("qwen3:4b", to: folder.url)
        let models = choice()
        models.choose(folder.url)
        models.choose(FileManager.default.temporaryDirectory.appending(path: "nowhere"))
        #expect(models.foundNothing)
        #expect(models.selected?.name == "qwen3:4b")
        models.choose(folder.url)
        #expect(!models.foundNothing)
    }

    @Test func aModelThatIsGoneIsNoticed() throws {
        try FakeOllama.add("qwen3:4b", to: folder.url)
        let models = choice()
        models.choose(folder.url)
        try FileManager.default.removeItem(at: folder.url.appending(path: "models/blobs"))
        models.refresh()
        #expect(models.isMissing)
        #expect(!models.isReady)
        try FakeOllama.add("qwen3:4b", to: folder.url)
        models.refresh()
        #expect(models.selected?.name == "qwen3:4b", "it came back")
    }

    @Test func theModelIsTriedOut() async throws {
        try FakeOllama.add("qwen3:4b", to: folder.url)
        let works = FakeLanguageModel { _ in "да" }
        let models = choice(works)
        models.choose(folder.url)
        #expect(models.check == nil)
        models.tryOut()
        #expect(models.check == .running)
        await models.waitForCheck()
        #expect(models.check == .works)

        let broken = choice(FakeLanguageModel { _ in throw LanguageModelError.cannotLoad })
        broken.tryOut()
        await broken.waitForCheck()
        #expect(broken.check == .failed(.cannotLoad))
        #expect(!broken.isReady)
    }
}
