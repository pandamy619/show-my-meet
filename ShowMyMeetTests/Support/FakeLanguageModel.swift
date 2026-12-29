import Foundation
import Synchronization

@testable import ShowMyMeet

/// Answers with what the test says.
final class FakeLanguageModel: LanguageModel {
    private let reply: @Sendable (LanguageRequest) async throws -> String
    private let asked = Mutex<[LanguageRequest]>([])
    private let unloads = Mutex(0)

    init(_ reply: @escaping @Sendable (LanguageRequest) async throws -> String = { _ in "" }) {
        self.reply = reply
    }

    var requests: [LanguageRequest] { asked.withLock { $0 } }
    var timesUnloaded: Int { unloads.withLock { $0 } }

    func answer(_ request: LanguageRequest) async throws -> LanguageAnswer {
        asked.withLock { $0.append(request) }
        try Task.checkCancellation()
        return LanguageAnswer(text: try await reply(request), isComplete: true, promptTokens: 1, answerTokens: 1)
    }

    func unload() async {
        unloads.withLock { $0 += 1 }
    }
}
