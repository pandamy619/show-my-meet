import Foundation
import Observation

/// Makes the summaries of meetings, one after another and never while a call is recorded, and keeps what the windows
/// show of summaries and tasks.
@MainActor
@Observable
final class SummaryCenter {
    enum Work: Equatable {
        /// For the end of a call or for another summary.
        case waiting
        /// What is ready so far.
        case running(MeetingSummary, [MeetingTask])
        case failed(LanguageModelError?)
    }

    /// Of the meetings that were opened.
    private(set) var summaries: [UUID: MeetingSummary] = [:]
    /// Of all meetings.
    private(set) var tasks: [MeetingTask] = []
    private(set) var work: [UUID: Work] = [:]
    /// Tasks closed or opened a moment ago, by the status they had. They keep their place until the change was seen.
    private(set) var held: [UUID: TaskStatus] = [:]
    let models: ModelChoice

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let pause: @Sendable () async throws -> Void
    @ObservationIgnored private let hold: @Sendable () async throws -> Void
    @ObservationIgnored private var releases: [UUID: Task<Void, Never>] = [:]
    /// Whether something more important runs: a recording.
    @ObservationIgnored var isBusy: @MainActor () -> Bool = { false }
    /// Called when a change of the owner could not be saved.
    @ObservationIgnored var onFailure: @MainActor (any Error) -> Void = { _ in }
    @ObservationIgnored private var queue: [UUID] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var current: (meeting: UUID, task: Task<Void, any Error>)?

    init(
        store: LibraryStore, models: ModelChoice, now: @escaping () -> Date = { Date() },
        pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(2)) },
        hold: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(900)) }
    ) {
        self.store = store
        self.models = models
        self.now = now
        self.pause = pause
        self.hold = hold
    }

    // MARK: Showing

    func load(_ meeting: UUID) async {
        await read { self.summaries[meeting] = try await self.store.summary(of: meeting) }
    }

    func loadTasks() async {
        await read { self.tasks = try await self.store.tasks() }
    }

    func tasks(of meeting: UUID) -> [MeetingTask] {
        tasks.filter { $0.meetingID == meeting }.sorted(by: MeetingTask.order)
    }

    /// The task with the status by which lists place it.
    func placed(_ task: MeetingTask) -> MeetingTask {
        var placed = task
        placed.status = held[task.id] ?? task.status
        return placed
    }

    private func read(_ body: () async throws -> Void) async {
        do {
            try await body()
        } catch LibraryError.meetingNotFound {
            // Deleted meanwhile.
        } catch {
            AppLogger.library.error("Cannot read a summary: \(String(describing: error), privacy: .private)")
        }
    }

    // MARK: Changes

    func change(_ task: MeetingTask) async {
        await change { try await self.store.changeTask(task) }
    }

    func give(_ task: MeetingTask, to person: Assignee) async {
        var changed = task
        (changed.assignee, changed.isAssigneeSure) = (person, true)
        await change(changed)
    }

    func setStatus(_ status: TaskStatus, of task: MeetingTask) async {
        releases[task.id]?.cancel()
        held[task.id] = held[task.id] ?? task.status
        await change { try await self.store.setStatus(status, ofTask: task.id) }
        release(task.id)
    }

    /// Lets a task go to its new place after a while. Another click meanwhile starts the while again.
    private func release(_ task: UUID) {
        releases[task]?.cancel()
        releases[task] = Task {
            try? await hold()
            if !Task.isCancelled {
                held[task] = nil
                releases[task] = nil
            }
        }
    }

    private func change(_ body: () async throws -> Void) async {
        do {
            try await body()
        } catch {
            onFailure(error)
        }
        await loadTasks()
    }

    // MARK: Making

    /// The meeting has its final text. Without a model the owner can ask for the summary later.
    func meetingSettled(_ meeting: UUID) async {
        guard models.isReady, (try? await store.summary(of: meeting)) == .some(nil) else {
            return
        }
        await make(meeting)
    }

    /// Makes the summary, or makes it again. Tasks the owner has touched stay as they are.
    func make(_ meeting: UUID) async {
        guard models.selected != nil, !queue.contains(meeting), current?.meeting != meeting else {
            return
        }
        await read { try await self.store.setAwaitsSummary(true, meeting) }
        queue.append(meeting)
        work[meeting] = .waiting
        start()
    }

    /// Summaries the last run did not get to.
    func finishOld() async {
        await loadTasks()
        await read {
            for meeting in try await self.store.meetingsAwaitingSummary() {
                await self.make(meeting)
            }
        }
    }

    /// The meeting was deleted.
    func forget(_ meeting: UUID) {
        queue.removeAll { $0 == meeting }
        if current?.meeting == meeting {
            current?.task.cancel()
        }
        work[meeting] = nil
        summaries[meeting] = nil
        tasks.removeAll { $0.meetingID == meeting }
    }

    private func start() {
        guard worker == nil else {
            return
        }
        worker = Task {
            while let meeting = queue.first {
                if isBusy() {
                    guard (try? await pause()) != nil else {
                        break
                    }
                } else {
                    queue.removeFirst()
                    await run(meeting)
                }
            }
            worker = nil
            models.release()
        }
    }

    private func run(_ meeting: UUID) async {
        guard let model = models.model(), let name = models.selected?.name else {
            work[meeting] = nil
            return
        }
        let job = Task { try await summarize(meeting, model, name) }
        current = (meeting, job)
        // A call that begins now needs the Mac more.
        let watch = Task {
            while !Task.isCancelled {
                if isBusy() {
                    job.cancel()
                    return
                }
                try? await pause()
            }
        }
        let result = await job.result
        watch.cancel()
        current = nil
        switch result {
        case .success:
            work[meeting] = nil
        case .failure(let error) where error is CancellationError:
            if work[meeting] != nil {
                queue.insert(meeting, at: 0)
                work[meeting] = .waiting
            }
        case .failure(let error):
            AppLogger.language.error("No summary: \(String(describing: error), privacy: .private)")
            if work[meeting] != nil {
                work[meeting] = .failed(error as? LanguageModelError)
                // Tried again when the owner asks for it, not at every launch.
                await read { try await self.store.setAwaitsSummary(false, meeting) }
            }
        }
    }

    private func summarize(_ id: UUID, _ model: any LanguageModel, _ name: String) async throws {
        guard let meeting = try await store.meetings().first(where: { $0.id == id }) else {
            return
        }
        let speakers = try await store.speakers(of: id)
        let source = SummarySource(
            meeting: meeting, speakers: speakers, lines: try await store.phrases(of: id), model: name, now: now())
        work[id] = .running(source.summary(SummaryDraft()), [])
        let draft = try await Summarizer(model: model).summarize(source.text) { [weak self] draft in
            await self?.show(source.summary(draft), source.tasks(draft), id)
        }
        try Task.checkCancellation()
        try await store.saveSummary(source.summary(draft), tasks: source.tasks(draft), of: id)
        await load(id)
        await loadTasks()
    }

    private func show(_ summary: MeetingSummary, _ tasks: [MeetingTask], _ meeting: UUID) {
        if work[meeting] != nil {
            work[meeting] = .running(summary, tasks)
        }
    }

    /// For tests: until there is nothing left to do.
    func waitUntilIdle() async {
        await worker?.value
    }
}

/// A meeting as the model reads it, and the way back from the model's answer to its speakers and times.
private struct SummarySource: Sendable {
    let text: SummaryText
    private let meeting: Meeting
    private let speakers: [String: Speaker]
    private let model: String
    private let now: Date

    init(meeting: Meeting, speakers: [Speaker], lines: [TranscriptLine], model: String, now: Date) {
        self.meeting = meeting
        self.model = model
        self.now = now
        let names = Dictionary(uniqueKeysWithValues: speakers.map { ($0.id, $0.displayName) })
        self.speakers = Dictionary(speakers.map { ($0.displayName, $0) }) { first, _ in first }
        text = SummaryText(lines) { line in
            if case .speaker(let id) = line.author, let name = names[id] { name } else { String(localized: "Others") }
        }
    }

    func summary(_ draft: SummaryDraft) -> MeetingSummary {
        func points(_ found: [SummaryDraft.Point]) -> [MeetingSummary.Point] {
            found.map { MeetingSummary.Point(text: $0.text, start: start($0.remarks)) }.sorted { $0.start < $1.start }
        }
        let unnamed = speakers.filter { $0.value.name.isEmpty }.mapValues(\.id)
        return MeetingSummary(
            gist: draft.gist, decisions: points(draft.decisions), questions: points(draft.questions), model: model,
            madeAt: now, unnamed: unnamed)
    }

    func tasks(_ draft: SummaryDraft) -> [MeetingTask] {
        draft.tasks.map { task in
            let assignee: Assignee =
                if task.author == SummaryText.me {
                    .me
                } else if let speaker = task.author.flatMap({ speakers[$0] }) {
                    .speaker(speaker.id, name: speaker.displayName)
                } else {
                    .nobody
                }
            // Whoever is only spoken of may not even know of it. The owner was there and is asked about on their own.
            let isSure =
                task.remarks.contains { text.remarks[$0].author == task.author }
                || assignee == .me && task.isAuthorChecked
            return MeetingTask(
                id: task.id, meetingID: meeting.id, title: task.title, assignee: assignee,
                isAssigneeSure: isSure || assignee == .nobody, dueText: task.due,
                dueDate: task.due.flatMap { DueDate.date($0, from: meeting.startedAt) }, start: start(task.remarks))
        }
    }

    private func start(_ remarks: [Int]) -> TimeInterval {
        remarks.min().map { text.remarks[$0].start } ?? 0
    }
}
