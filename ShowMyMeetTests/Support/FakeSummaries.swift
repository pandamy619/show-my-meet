import Foundation

@testable import ShowMyMeet

/// A language model that finds what the test wants in a meeting.
struct FakeSummaries: Sendable {
    struct Found: Sendable {
        let title: String
        var due: String?
        /// The numbers of the lines.
        let lines: [Int]

        fileprivate var json: [String: Any] { ["task": title, "due": due as Any, "lines": lines] }
    }

    /// By person; `SummaryPrompt.nobody` for work nobody took.
    var tasks: [String: [Found]] = [:]
    var decisions: [(String, [Int])] = []
    var questions: [(String, [Int])] = []
    var gist = "Суть."
    /// What the owner is asked for, found by the question about them.
    var owned: [Found] = []
    /// What turns out to be done, thought aloud or answered when it is checked, by a part of its text.
    var refused: [String] = []
    /// Who really does a task, by a part of its text.
    var assigned: [String: String] = [:]
    /// Tasks that are the same work when they contain one of these.
    var same: [String] = []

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
                        "who": name, "about": "\(name) говорит", "tasks": (tasks[name] ?? []).map(\.json),
                    ] as [String: Any]
                })
        }
        if request.question == SummaryPrompt.outcome {
            return try json([
                "decisions": decisions.map { ["text": $0.0, "lines": $0.1] },
                "questions": questions.map { ["text": $0.0, "lines": $0.1] },
            ])
        }
        if [SummaryPrompt.gist, SummaryPrompt.partGist, SummaryPrompt.wholeGist].contains(request.question) {
            return gist
        }
        if request.question == SummaryPrompt.owned {
            return try json(owned.map(\.json))
        }
        if let checks = checks(request.question) {
            return try json(checks)
        }
        return same.contains { request.text.contains($0) } ? "да" : "нет"
    }

    /// Answers for every find of a list; nil when it is another question.
    private func checks(_ question: String) -> [[String: Any]]? {
        let kinds: (good: String, bad: String)
        if question.hasPrefix("Задание. Проверь записи о задачах") {
            kinds = (SummaryPrompt.TaskKind.ahead.rawValue, SummaryPrompt.TaskKind.done.rawValue)
        } else if question.hasPrefix("Задание. Проверь записи о решениях") {
            kinds = (SummaryPrompt.DecisionKind.agreed.rawValue, SummaryPrompt.DecisionKind.idea.rawValue)
        } else if question.hasPrefix("Задание. Проверь записи об открытых вопросах") {
            kinds = (SummaryPrompt.QuestionKind.open.rawValue, SummaryPrompt.QuestionKind.answered.rawValue)
        } else {
            return nil
        }
        let list = question.split(separator: "\n").dropFirst().prefix { $0.hasPrefix("- ") }
        return list.map { item in
            let isRefused = refused.contains { item.contains($0) }
            // A task ends with whoever it was found with, in brackets.
            let who = item.split(separator: "(").last?.split(separator: ";").first
            return [
                "said": "", "kind": isRefused ? kinds.bad : kinds.good,
                "who": assigned.first { item.contains($0.key) }?.value ?? String(who ?? ""),
            ]
        }
    }

    private func json(_ value: Any) throws -> String {
        String(bytes: try JSONSerialization.data(withJSONObject: value), encoding: .utf8) ?? ""
    }
}
