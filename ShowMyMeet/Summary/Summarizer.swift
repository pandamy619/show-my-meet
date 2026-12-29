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
        /// One of `SummaryText.authors`; nil when nobody was named.
        var author: String?
        /// The check came to the same person.
        var isAuthorChecked = false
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
            let found = try await read(part, of: text, isWhole: parts.count == 1, known: draft)
            for task in found.tasks where try await draft.isNew(task, model) {
                draft.tasks.append(task)
            }
            draft.decisions += found.decisions
            draft.questions += found.questions
            draft.gist = parts.count == 1 ? found.gist : ""
            notes.append(found.gist)
            await progress(draft)
        }
        if draft.tasks.isEmpty, draft.decisions.isEmpty {
            // Nothing came of it, so it was a chat, and its questions were not for later.
            draft.questions = []
        }
        if parts.count > 1 {
            let known = draft.decisions.map { "Решение: \($0.text)" } + draft.tasks.map { "Задача: \($0.title)" }
            draft.gist = try await gist(
                SummaryPrompt.wholeGist, of: (notes + known).joined(separator: "\n").middleOut(letters: partLetters),
                SummaryPrompt.notes)
        }
        await progress(draft)
        return draft
    }

    // MARK: Checks

    /// The tasks still to be done, each with whoever is to do it.
    private func checked(
        _ tasks: [SummaryDraft.Task], in part: Range<Int>, of text: SummaryText
    ) async throws -> [SummaryDraft.Task] {
        guard !tasks.isEmpty else {
            return []
        }
        func name(_ author: String?) -> String {
            author == SummaryText.me ? SummaryPrompt.owner : author ?? SummaryPrompt.nobody
        }
        let checks: [TaskCheck] = try await ask(
            SummaryPrompt.checkTasks(
                tasks.map { task in
                    let places = task.remarks.map { "\($0 + 1)" }.joined(separator: ", ")
                    return "\(task.title) (\(name(task.author)); реплики \(places))"
                }), about: part, of: text,
            form: SummaryPrompt.checkTasksForm(tasks.map(\.title), text.authors.map(name)), longest: 150 * tasks.count)
        return zip(tasks, checks).compactMap { task, check in
            guard check.kind == .ahead, !check.said.lowercased().hasPrefix(SummaryPrompt.unsaid) else {
                return nil
            }
            var task = task
            task.isAuthorChecked = check.who == name(task.author)
            if check.who == SummaryPrompt.nobody {
                task.author = nil
            } else if task.author != SummaryText.me {
                // What the owner is to look at is often what someone else is to send. It stays the owner's.
                task.author = text.authors.first { name($0) == check.who }
            }
            return task
        }
    }

    private func checked(
        decisions: [SummaryDraft.Point], in part: Range<Int>, of text: SummaryText
    ) async throws -> [SummaryDraft.Point] {
        guard !decisions.isEmpty else {
            return []
        }
        let checks: [DecisionCheck] = try await ask(
            SummaryPrompt.checkDecisions(decisions.map(\.text)), about: part, of: text,
            form: SummaryPrompt.checkDecisionsForm(decisions.map(\.text)), longest: 150 * decisions.count)
        return zip(decisions, checks).filter { [.agreed, .announced].contains($1.kind) }.map(\.0)
    }

    private func checked(
        questions: [SummaryDraft.Point], in part: Range<Int>, of text: SummaryText
    ) async throws -> [SummaryDraft.Point] {
        guard !questions.isEmpty else {
            return []
        }
        let checks: [QuestionCheck] = try await ask(
            SummaryPrompt.checkQuestions(questions.map(\.text)), about: part, of: text,
            form: SummaryPrompt.checkQuestionsForm(questions.map(\.text)), longest: 150 * questions.count)
        return zip(questions, checks).filter { [.open, .later].contains($1.kind) }.map(\.0)
    }

    private func ask<Answer: Decodable>(
        _ question: String, about part: Range<Int>, of text: SummaryText, form: String, longest: Int
    ) async throws -> Answer {
        try await ask(
            LanguageRequest(
                instructions: SummaryPrompt.transcript, text: text.text(part, owner: SummaryPrompt.owner),
                question: question), form: form, longest: longest)
    }

    /// What the owner has to do.
    private func owned(in part: Range<Int>, of text: SummaryText) async throws -> [SummaryDraft.Task] {
        guard text.remarks[part].contains(where: { $0.author == SummaryText.me }) else {
            return []
        }
        let found: [PersonAnswer.Task] = try await ask(
            SummaryPrompt.owned, about: part, of: text, form: SummaryPrompt.ownedForm, longest: 600)
        return tasks(found, of: SummaryText.me, in: part, of: text)
    }

    /// What one part comes to. All questions but the first are about the same text, which the model reads only once.
    private func read(
        _ part: Range<Int>, of text: SummaryText, isWhole: Bool, known: SummaryDraft
    ) async throws -> SummaryDraft {
        let others = try await people(in: part, of: text)
        // In a chat the model still finds something for one person or for nobody. Where nobody who spoke has a thing to
        // do, there was no work.
        let isWork = others.contains { $0.author != nil }
        let mine = isWork ? try await owned(in: part, of: text) : []
        let tasks = isWork ? try await checked((mine + others).withoutRepeats, in: part, of: text) : []
        let (decisions, questions) = try await outcome(of: part, in: text)
        let isNew = { (point: SummaryDraft.Point) in
            known.isNew(point) && !tasks.contains { $0.title.isAlike(point.text) }
        }
        let agreed = try await checked(decisions: decisions.filter { isNew($0) && !$0.text.isWork }, in: part, of: text)
        let open = try await checked(
            questions: questions.filter { isNew($0) && wasSaid($0, in: text) }, in: part, of: text)
        let gist = try await gist(
            isWhole ? SummaryPrompt.gist : SummaryPrompt.partGist, of: text.text(part, owner: SummaryPrompt.owner),
            SummaryPrompt.transcript)
        return SummaryDraft(gist: gist, decisions: agreed, questions: open, tasks: tasks)
    }

    /// The model turns statements into questions. A real one shares most of its words with what was said.
    private func wasSaid(_ question: SummaryDraft.Point, in text: SummaryText) -> Bool {
        let said = Set(question.remarks.flatMap { text.remarks[$0].text.stems })
        let stems = question.text.stems
        return Double(stems.intersection(said).count) > Double(stems.count) * 0.6
    }

    private func gist(_ question: String, of text: String, _ instructions: String) async throws -> String {
        try await model.answer(
            LanguageRequest(
                instructions: instructions, text: text, question: question, grammar: SummaryPrompt.gistForm,
                longestAnswer: 400)
        ).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Everyone who spoke

    private func people(
        in part: Range<Int>, of text: SummaryText
    ) async throws -> [SummaryDraft.Task] {
        let words = text.remarks[part].reduce(into: [String: Int]()) {
            $0[$1.author, default: 0] += $1.text.split(separator: " ").count
        }
        let people = text.authors.filter { words[$0, default: 0] >= Self.leastWords }
        guard !people.isEmpty else {
            return []
        }
        let answers: [PersonAnswer] = try await ask(
            LanguageRequest(instructions: SummaryPrompt.people, text: text.text(part)),
            form: SummaryPrompt.peopleForm(people + [SummaryPrompt.nobody]),
            longest: 500 + 250 * people.count)
        return answers.flatMap {
            tasks($0.tasks, of: $0.who == SummaryPrompt.nobody ? nil : $0.who, in: part, of: text)
        }
    }

    private func tasks(
        _ found: [PersonAnswer.Task], of author: String?, in part: Range<Int>, of text: SummaryText
    ) -> [SummaryDraft.Task] {
        found.compactMap { found in
            let remarks = found.lines.map { $0 - 1 }.filter(part.contains).sorted()
            return remarks.isEmpty
                ? nil
                : SummaryDraft.Task(
                    title: found.task.asSentence, author: author,
                    due: due(found.due, said: remarks, in: text)
                        ?? due(DueDate.phrase(in: found.task), said: remarks, in: text), remarks: remarks)
        }
    }

    /// The model likes to add "today" to everything: a time counts only when it was said there.
    private func due(_ due: String?, said remarks: [Int], in text: SummaryText) -> String? {
        guard let due = due?.trimmingCharacters(in: .whitespacesAndNewlines), !due.isEmpty else {
            return nil
        }
        let near = remarks.flatMap { [$0 - 1, $0, $0 + 1] }.filter(text.remarks.indices.contains)
        // "Within two days" the model likes to retell as "in two days".
        let within = due.lowercased().hasPrefix("через ") ? "за " + due.dropFirst(6) : due
        if within != due, near.contains(where: { text.remarks[$0].text.lowercased().contains(within.lowercased()) }) {
            return within
        }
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
            SummaryPrompt.outcome, about: part, of: text, form: SummaryPrompt.outcomeForm, longest: 900)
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
    let tasks: [Task]
}

private struct TaskCheck: Decodable {
    let said: String
    let kind: SummaryPrompt.TaskKind
    let who: String
}

private struct DecisionCheck: Decodable {
    let kind: SummaryPrompt.DecisionKind
}

private struct QuestionCheck: Decodable {
    let kind: SummaryPrompt.QuestionKind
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
    /// Not there yet in other words. The model is asked only about tasks that may be the same.
    fileprivate func isNew(_ task: Task, _ model: any LanguageModel) async throws -> Bool {
        for other in tasks {
            if other.isAlike(task) {
                return false
            }
            let near = other.remarks.contains { one in task.remarks.contains { abs($0 - one) <= 8 } }
            // What two people do is not the same work, though the model takes one for a part of the other.
            let isOnePerson = other.author == task.author || other.author == nil || task.author == nil
            if isOnePerson, near || other.title.likeness(task.title) >= 0.25 {
                let answer = try await model.answer(
                    LanguageRequest(
                        instructions: "", text: SummaryPrompt.same(other.title, task.title),
                        grammar: SummaryPrompt.yesOrNo, longestAnswer: 8))
                if answer.text.hasPrefix(SummaryPrompt.yes) {
                    return false
                }
            }
        }
        return true
    }

    /// Neither there yet nor someone's task: the model likes to repeat tasks as decisions.
    fileprivate func isNew(_ point: Point) -> Bool {
        !(decisions + questions).contains { $0.isSame(as: point) } && !tasks.contains { $0.title.isAlike(point.text) }
    }
}

extension SummaryDraft.Task {
    /// The same work in nearly the same words. A few common words are enough only for one person's tasks: "Prepare the
    /// data" is not the "Show the demo if the data is prepared" of someone else.
    fileprivate func isAlike(_ other: Self) -> Bool {
        let (one, two) = (title.stems, other.title.stems)
        let common = Double(one.intersection(two).count) / Double(max(1, one.union(two).count))
        return common >= 0.5 || author == other.author && title.isAlike(other.title)
    }
}

extension [SummaryDraft.Task] {
    /// The model falls into saying the same again and again.
    fileprivate var withoutRepeats: Self {
        reduce(into: []) { tasks, task in
            if !tasks.contains(where: { $0.isAlike(task) }) {
                tasks.append(task)
            }
        }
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
        likeness(other) >= 0.7
    }

    /// The share of the shorter text's words that the other has.
    func likeness(_ other: String) -> Double {
        let (one, two) = (stems, other.stems)
        let shorter = min(one.count, two.count)
        return shorter > 0 ? Double(one.intersection(two).count) / Double(shorter) : self == other ? 1 : 0
    }

    /// "It has to be done" is a task, however sure the model is that it was decided.
    fileprivate var isWork: Bool {
        ["нужно", "надо", "необходимо", "требуется", "предстоит"].contains { lowercased().hasPrefix($0) }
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
