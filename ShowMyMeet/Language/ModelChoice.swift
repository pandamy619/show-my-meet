import Foundation
import Observation

/// The language model the owner chose, which can be changed at any time. The app may read the place it is in because
/// the owner pointed to it; a bookmark keeps that right after a relaunch.
@MainActor
@Observable
final class ModelChoice {
    enum Check: Equatable {
        case running
        case works
        case failed(LanguageModelError)
    }

    private enum Key {
        static let place = "languageModelPlace"
        static let model = "languageModelName"
    }

    /// The file or folder the owner chose. nil until then.
    private(set) var place: URL?
    private(set) var models: [FoundModel] = []
    private(set) var selected: FoundModel?
    /// Of the selected model. nil when it was not tried since the launch.
    private(set) var check: Check?
    /// The last place the owner pointed to had no model in it.
    private(set) var foundNothing = false

    let memory: UInt64
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeModel: @Sendable (URL) -> any LanguageModel
    @ObservationIgnored private var loaded: (file: URL, model: any LanguageModel)?
    @ObservationIgnored private var checking: Task<Void, Never>?
    /// Called when another model was chosen.
    @ObservationIgnored var onChange: @MainActor () -> Void = {}

    init(
        defaults: UserDefaults, memory: UInt64 = ProcessInfo.processInfo.physicalMemory,
        makeModel: @escaping @Sendable (URL) -> any LanguageModel = { LanguageEngine(file: $0) }
    ) {
        self.defaults = defaults
        self.memory = memory
        self.makeModel = makeModel
        guard let bookmark = defaults.data(forKey: Key.place) else {
            return
        }
        var isStale = false
        guard
            let url = try? URL(
                resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil,
                bookmarkDataIsStale: &isStale)
        else {
            return
        }
        // Kept for as long as the app runs: a model is read from its file all the time.
        _ = url.startAccessingSecurityScopedResource()
        place = url
        if isStale {
            save(url)
        }
        refresh()
    }

    /// Whether there is a model to ask.
    var isReady: Bool { selected != nil && (check.map { $0 == .works || $0 == .running } ?? true) }

    /// The model the owner chose is not there any more: deleted, or on a disk that is not connected.
    var isMissing: Bool { place != nil && selected == nil }

    var isTooLarge: Bool { selected.map { ModelFolder.isTooLarge($0, memory: memory) } ?? false }

    /// Uses the models of another place. The old one stays when there are none in the new.
    func choose(_ url: URL) {
        let isAllowed = url.startAccessingSecurityScopedResource()
        let found = ModelFolder.models(at: url)
        foundNothing = found.isEmpty
        guard !found.isEmpty else {
            if isAllowed {
                url.stopAccessingSecurityScopedResource()
            }
            return
        }
        place?.stopAccessingSecurityScopedResource()
        place = url
        save(url)
        models = found
        let known = found.first { $0.name == defaults.string(forKey: Key.model) }
        select(known ?? ModelFolder.best(of: found, memory: memory))
    }

    func select(_ model: FoundModel?) {
        selected = model
        defaults.set(model?.name, forKey: Key.model)
        check = nil
        release()
        onChange()
    }

    /// Stops using a language model. The files stay where they are.
    func forget() {
        place?.stopAccessingSecurityScopedResource()
        place = nil
        models = []
        foundNothing = false
        defaults.removeObject(forKey: Key.place)
        select(nil)
    }

    /// Looks at the place again: models come and go without the app.
    func refresh() {
        guard let place else {
            return
        }
        models = ModelFolder.models(at: place)
        let name = defaults.string(forKey: Key.model)
        let now = models.first { $0.name == name }
        if now != selected {
            selected = now
            check = nil
            release()
        }
    }

    /// The chosen model, ready to be asked. It stays in memory until `release`.
    func model() -> (any LanguageModel)? {
        guard let selected else {
            return nil
        }
        if let loaded, loaded.file == selected.file {
            return loaded.model
        }
        let model = makeModel(selected.file)
        loaded = (selected.file, model)
        return model
    }

    /// Gives the memory of the model back.
    func release() {
        guard let old = loaded?.model else {
            return
        }
        loaded = nil
        Task { await old.unload() }
    }

    /// Asks the model for a word, so that a file that does not work shows now and not after a meeting.
    func tryOut() {
        guard let selected, check != .running, let model = model() else {
            return
        }
        check = .running
        checking = Task {
            var result = Check.works
            do {
                _ = try await model.answer(
                    LanguageRequest(
                        instructions: "Ответь одним словом.", text: "Ты готов?", grammar: #"root ::= "да" | "нет""#,
                        longestAnswer: 8))
            } catch {
                result = .failed(error as? LanguageModelError ?? .cannotLoad)
                AppLogger.language.error("The model does not work: \(String(describing: error), privacy: .private)")
            }
            // The owner may have chosen another one meanwhile.
            if self.selected == selected {
                check = result
                release()
            }
        }
    }

    func waitForCheck() async {
        await checking?.value
    }

    private func save(_ url: URL) {
        do {
            let bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
            defaults.set(bookmark, forKey: Key.place)
        } catch {
            // It works until the app quits; then the owner is asked again.
            AppLogger.language.error("Cannot keep the model's place: \(String(describing: error), privacy: .private)")
        }
    }
}
