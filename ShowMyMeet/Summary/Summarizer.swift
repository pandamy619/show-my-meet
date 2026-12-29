import Foundation

/// What a meeting comes to, as the model sees it. Numbers of remarks are places in `SummaryText.remarks`.
struct SummaryDraft: Sendable, Equatable {
    struct Point: Sendable, Equatable {
        let text: String
        let remarks: [Int]
    }

    struct Task: Sendable, Equatable {
        var id = UUID()
        let title: String
        /// One of `SummaryText.authors`.
        let author: String
        /// As it was said.
        let due: String?
        let remarks: [Int]
    }

    var gist = ""
    var decisions: [Point] = []
    var questions: [Point] = []
    var tasks: [Task] = []
}

/// Sums a meeting up with a language model. The model goes through everyone who spoke, because asked for tasks at large
/// it leaves half of them out, and each task it finds is checked once more against what was said.
struct Summarizer: Sendable {
    let model: any LanguageModel

    /// So much text, in letters, the model reads with attention at once.
    var partLetters = 9000
    /// The last remarks of a part are read again with the next one.
    var overlap = 4
    /// Whoever says less than this in a part is not asked about.
    private static let leastWords = 4

    /// - Parameter progress: gets what is ready so far, after every step.
    func summarize(
        _ text: SummaryText, progress: @Sendable (SummaryDraft) async -> Void = { _ in }
    ) async throws -> SummaryDraft {
        var draft = SummaryDraft()
        var notes: [String] = []
        let parts = text.parts(letters: partLetters, overlap: overlap)
        for part in parts {
            let (found, abouts) = try await people(in: part, of: text)
            notes += abouts
            for task in found where !draft.tasks.contains(where: { $0.isSame(as: task) }) {
                let said = text.around(task.remarks, before: 2, after: 2)
                if try await isTrue(SummaryPrompt.checkTask(task.title, who: task.author), said, in: text) {
                    draft.tasks.append(task)
                    await progress(draft)
                }
            }
            let (decisions, questions) = try await outcome(of: part, in: text)
            if parts.count == 1 {
                // Right after the last question about the same text, so the model does not read it again.
                draft.gist = try await gist(
                    of: text.text(part, owner: SummaryPrompt.owner), SummaryPrompt.transcript)
                await progress(draft)
            }
            for point in decisions where draft.isNew(point) {
                let said = text.around(point.remarks, before: 2, after: 3)
                if try await isTrue(SummaryPrompt.checkDecision(point.text), said, in: text) {
                    draft.decisions.append(point)
                }
            }
            for point in questions where draft.isNew(point) && wasSaid(point, in: text) {
                // The answer may come later.
                let said = text.around(point.remarks, before: 1, after: 6)
                if try await isTrue(SummaryPrompt.checkQuestion(point.text), said, in: text) {
                    draft.questions.append(point)
                }
            }
            await progress(draft)
        }
        if draft.tasks.isEmpty, draft.decisions.isEmpty {
            // Nothing came of it, so it was a chat, and its questions were not for later.
            draft.questions = []
        }
        if parts.count > 1 {
            let decisions = draft.decisions.map { "- \($0.text)" }
            draft.gist = try await gist(
                of: (notes + decisions).joined(separator: "\n").middleOut(letters: partLetters), SummaryPrompt.notes)
        }
        await progress(draft)
        return draft
    }

    /// The model turns statements into questions. A real one shares most of its words with what was said.
    private func wasSaid(_ question: SummaryDraft.Point, in text: SummaryText) -> Bool {
        let said = Set(question.remarks.flatMap { text.remarks[$0].text.stems })
        let stems = question.text.stems
        return Double(stems.intersection(said).count) > Double(stems.count) * 0.6
    }

    private func isTrue(_ question: String, _ remarks: [Int], in text: SummaryText) async throws -> Bool {
        try await model.answer(
            LanguageRequest(
                instructions: SummaryPrompt.check, text: text.text(remarks), question: question,
                grammar: SummaryPrompt.checkForm, longestAnswer: 8)
        ).text.hasPrefix(SummaryPrompt.yes)
    }

    private func gist(of text: String, _ instructions: String) async throws -> String {
        try await model.answer(
            LanguageRequest(
                instructions: instructions, text: text, question: SummaryPrompt.gist, grammar: SummaryPrompt.gistForm,
                longestAnswer: 400)
        ).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Everyone who spoke

    private func people(
        in part: Range<Int>, of text: SummaryText
    ) async throws -> (tasks: [SummaryDraft.Task], notes: [String]) {
        let words = text.remarks[part].reduce(into: [String: Int]()) {
            $0[$1.author, default: 0] += $1.text.split(separator: " ").count
        }
        let people = text.authors.filter { words[$0, default: 0] >= Self.leastWords }
        guard !people.isEmpty else {
            return ([], [])
        }
        let answers: [PersonAnswer] = try await ask(
            LanguageRequest(instructions: SummaryPrompt.people, text: text.text(part)),
            form: SummaryPrompt.peopleForm(people),
            longest: 250 + 250 * people.count)
        var tasks: [SummaryDraft.Task] = []
        for answer in answers {
            for found in answer.tasks {
                let remarks = found.lines.map { $0 - 1 }.filter(part.contains)
                guard !remarks.isEmpty else {
                    continue
                }
                let task = SummaryDraft.Task(
                    title: found.task.asSentence, author: answer.who, due: due(found.due, said: remarks, in: text),
                    remarks: remarks.sorted())
                if !tasks.contains(where: { $0.isSame(as: task) }) {
                    tasks.append(task)
                }
            }
        }
        return (tasks, answers.map { "\($0.who): \($0.about)" })
    }

    /// The model likes to add "today" to everything: a time counts only when it was said there.
    private func due(_ due: String?, said remarks: [Int], in text: SummaryText) -> String? {
        guard let due = due?.trimmingCharacters(in: .whitespacesAndNewlines), !due.isEmpty else {
            return nil
        }
        let near = remarks.flatMap { [$0 - 1, $0, $0 + 1] }.filter(text.remarks.indices.contains)
        let said = Set(near.flatMap { text.remarks[$0].text.stems })
        let stems = due.stems
        return !stems.isEmpty && stems.allSatisfy(said.contains) && !["сейчас", "now"].contains(due.lowercased())
            ? due : nil
    }

    // MARK: Decisions and questions

    private func outcome(
        of part: Range<Int>, in text: SummaryText
    ) async throws -> (decisions: [SummaryDraft.Point], questions: [SummaryDraft.Point]) {
        let answer: OutcomeAnswer = try await ask(
            LanguageRequest(
                instructions: SummaryPrompt.transcript, text: text.text(part, owner: SummaryPrompt.owner),
                question: SummaryPrompt.outcome), form: SummaryPrompt.outcomeForm, longest: 900)
        func points(_ found: [OutcomeAnswer.Point]) -> [SummaryDraft.Point] {
            found.reduce(into: []) { points, point in
                let remarks = point.lines.map { $0 - 1 }.filter(part.contains).sorted()
                let new = SummaryDraft.Point(text: point.text.asSentence, remarks: remarks)
                if !remarks.isEmpty, !points.contains(where: { $0.isSame(as: new) }) {
                    points.append(new)
                }
            }
        }
        return (points(answer.decisions), points(answer.questions))
    }

    /// An answer cut off in the middle is asked for again once with more room; then it is an error.
    private func ask<Answer: Decodable>(
        _ request: LanguageRequest, form: String, longest: Int
    ) async throws -> Answer {
        var request = request
        request.grammar = form
        for room in [longest, longest * 2] {
            request.longestAnswer = room
            let answer = try await model.answer(request)
            if answer.isComplete {
                return try JSONDecoder().decode(Answer.self, from: Data(answer.text.utf8))
            }
        }
        throw LanguageModelError.endless
    }
}

private struct PersonAnswer: Decodable {
    struct Task: Decodable {
        let task: String
        let due: String?
        let lines: [Int]
    }
    let who: String
    let about: String
    let tasks: [Task]
}

private struct OutcomeAnswer: Decodable {
    struct Point: Decodable {
        let text: String
        let lines: [Int]
    }
    let decisions: [Point]
    let questions: [Point]
}

extension SummaryDraft {
    /// Neither there yet nor someone's task: the model likes to repeat tasks as decisions.
    fileprivate func isNew(_ point: Point) -> Bool {
        !(decisions + questions).contains { $0.isSame(as: point) } && !tasks.contains { $0.title.isAlike(point.text) }
    }
}

extension SummaryDraft.Task {
    /// The same work of the same person in other words.
    func isSame(as other: Self) -> Bool {
        author == other.author && title.isAlike(other.title)
    }
}

extension SummaryDraft.Point {
    func isSame(as other: Self) -> Bool {
        text.isAlike(other.text)
    }
}

extension String {
    /// The beginnings of the words: enough to find a word again in another form, Russian or English.
    var stems: Set<String> {
        Set(
            lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter && !$0.isNumber }
                .filter { $0.count > 2 || $0.contains(where: \.isNumber) }.map { String($0.prefix(4)) })
    }

    /// Whether most words of the shorter text are in the other.
    func isAlike(_ other: String) -> Bool {
        let (one, two) = (stems, other.stems)
        let shorter = min(one.count, two.count)
        return shorter > 0 ? Double(one.intersection(two).count) / Double(shorter) >= 0.7 : self == other
    }

    var asSentence: String {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) : text
        return bare.prefix(1).uppercased() + bare.dropFirst()
    }

    /// Leaves the middle out of a text that is too long.
    fileprivate func middleOut(letters: Int) -> String {
        count <= letters ? self : "\(prefix(letters / 2))\n…\n\(suffix(letters / 2))"
    }
}
