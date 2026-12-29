import Foundation

@testable import ShowMyMeet

/// A language model that finds what the test wants in a meeting.
struct FakeSummaries: Sendable {
    struct Found: Sendable {
        let title: String
        var due: String?
        /// The numbers of the lines.
        let lines: [Int]
    }

    /// By person.
    var tasks: [String: [Found]] = [:]
    var decisions: [(String, [Int])] = []
    var questions: [(String, [Int])] = []
    var gist = "Суть."
    /// Checks answered with no when they contain one of these.
    var refused: [String] = []

    var model: FakeLanguageModel { FakeLanguageModel { try reply(to: $0) } }

    private func reply(to request: LanguageRequest) throws -> String {
        if request.instructions == SummaryPrompt.people {
            // The people are in the form, in their order.
            let form = request.grammar ?? ""
            let people = form.components(separatedBy: #"\"who\": \""#).dropFirst().compactMap {
                $0.components(separatedBy: #"\""#).first
            }
            return try json(
                people.map { name in
                    [
                        "who": name, "about": "\(name) говорит",
                        "tasks": (tasks[name] ?? []).map {
                            ["task": $0.title, "due": $0.due as Any, "lines": $0.lines]
                        },
                    ] as [String: Any]
                })
        }
        if request.question == SummaryPrompt.outcome {
            return try json([
                "decisions": decisions.map { ["text": $0.0, "lines": $0.1] },
                "questions": questions.map { ["text": $0.0, "lines": $0.1] },
            ])
        }
        if request.question == SummaryPrompt.gist {
            return gist
        }
        return refused.contains { request.question.contains($0) } ? "нет" : "да"
    }

    private func json(_ value: Any) throws -> String {
        String(bytes: try JSONSerialization.data(withJSONObject: value), encoding: .utf8) ?? ""
    }
}
