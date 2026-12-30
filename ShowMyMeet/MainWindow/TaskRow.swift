import SwiftUI

/// Who a task can be given to.
struct TaskPeople {
    let speakers: [Speaker]
    /// Others of the project, and those the owner gave another task of the meeting, by name.
    let known: [String]

    @MainActor
    init(_ meeting: Meeting?, _ center: SpeakerCenter, _ summaries: SummaryCenter) {
        let speakers = meeting.flatMap { center.speakers[$0.id] } ?? []
        self.speakers = speakers
        let project = (meeting.map { center.peopleToChoose(in: $0.projectID) } ?? []).map(\.name)
        let typed = (meeting.map { summaries.tasks(of: $0.id) } ?? []).compactMap { task in
            if case .other(let name) = task.assignee { name } else { nil }
        }
        known = (project + typed).reduce(into: []) { names, name in
            if !speakers.contains(where: { $0.isNamed(name) }), !names.contains(where: { $0.isSameName(as: name) }) {
                names.append(name)
            }
        }
    }
}

/// What the popover of a task is for.
enum TaskEditing: Identifiable {
    case task
    /// The name of someone who is not in the list.
    case someoneElse

    var id: Self { self }
}

/// One task of a meeting: closed with a click, changed with a double click.
struct TaskRow: View {
    let task: MeetingTask
    let summaries: SummaryCenter
    let people: TaskPeople
    let canChange: Bool
    let show: (TimeInterval) -> Void
    @State private var editing: TaskEditing?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            TaskCheckbox(task: task, summaries: summaries).disabled(!canChange)
            VStack(alignment: .leading, spacing: 4) {
                TaskTitle(task: task)
                details.font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
            Spacer(minLength: 8)
            TimeLink(time: task.start, show: show)
        }
        .contentShape(.rect)
        .taskEditing(task, summaries, people, editing: $editing, canChange: canChange)
    }

    private var details: some View {
        HStack(spacing: 14) {
            AssigneeMenu(task: task, summaries: summaries, people: people, editing: $editing).disabled(!canChange)
            DueText(task: task)
            if !task.isAssigneeSure {
                Text("not sure who").foregroundStyle(Color(.Theme.alert))
            }
        }
    }
}

/// Who does a task. A click offers the people it can be given to.
struct AssigneeMenu: View {
    let task: MeetingTask
    let summaries: SummaryCenter
    let people: TaskPeople
    @Binding var editing: TaskEditing?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            choice(.me)
            Divider()
            ForEach(people.speakers) { choice(.speaker($0.id, name: $0.displayName)) }
            ForEach(people.known, id: \.self) { choice(.other($0)) }
            Button("Someone Else…") { editing = .someoneElse }
            Divider()
            choice(.nobody)
        } label: {
            HStack(spacing: 4) {
                Text(task.assignee.shown).lineLimit(1)
                if isEnabled {
                    Image(systemName: "chevron.down").font(.caption2)
                }
            }
            .contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .help(Text("Choose who does it"))
        .accessibilityLabel(Text("Who"))
        .accessibilityValue(Text(task.assignee.shown))
    }

    private func choice(_ person: Assignee) -> some View {
        // Choosing the same person again says that it is them for sure.
        Toggle(
            isOn: Binding(
                get: { task.assignee == person }, set: { _ in Task { await summaries.give(task, to: person) } })
        ) {
            Text(person.shown)
        }
    }
}

struct TaskCheckbox: View {
    let task: MeetingTask
    let summaries: SummaryCenter

    var body: some View {
        Toggle(
            isOn: Binding(
                get: { task.status == .done },
                set: { isDone in Task { await summaries.setStatus(isDone ? .done : .open, of: task) } })
        ) {
            Text("Done")
        }
        .toggleStyle(.checkbox).labelsHidden()
    }
}

struct TaskTitle: View {
    let task: MeetingTask
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let isOpen = task.status == .open
        Text(verbatim: task.title).font(.title3)
            .foregroundStyle(isOpen ? Color(.Theme.textPrimary) : Color(.Theme.textSecondary))
            .textRenderer(DrawnStrikethrough(progress: isOpen ? 0 : 1, color: Color(.Theme.textSecondary)))
            .fixedSize(horizontal: false, vertical: true)
            .animation(reducesMotion ? nil : .easeOut(duration: 0.35), value: isOpen)
    }
}

/// The date, and in quotes what was said.
private struct DueText: View {
    let task: MeetingTask

    var body: some View {
        if let date = task.dueDate {
            let shown = date.formatted(.dateTime.day().month(.wide))
            Text(verbatim: task.dueText.map { "«\($0)», \(shown)" } ?? shown)
            if task.isOverdue(Date()) {
                Text("overdue").foregroundStyle(Color(.Theme.alert))
            }
        } else if let said = task.dueText {
            Text(verbatim: "«\(said)»")
        } else {
            Text("no date was named")
        }
    }
}

extension Assignee {
    var shown: String {
        switch self {
        case .me: String(localized: "Me")
        case .nobody: String(localized: "Nobody yet")
        case .speaker(_, let name), .other(let name): name
        }
    }
}

extension View {
    /// Shows how a task goes to its new place, once it is let go.
    func movesTasks(_ summaries: SummaryCenter) -> some View {
        modifier(TaskMovement(held: summaries.held))
    }

    /// Double click to change a task, and a menu to dismiss it.
    func taskEditing(
        _ task: MeetingTask, _ summaries: SummaryCenter, _ people: TaskPeople,
        editing: Binding<TaskEditing?>, canChange: Bool = true
    ) -> some View {
        onTapGesture(count: 2) { editing.wrappedValue = canChange ? .task : nil }
            .contextMenu {
                if canChange {
                    Button("Edit…") { editing.wrappedValue = .task }
                    if task.status == .open {
                        Button("Not a Task") { Task { await summaries.setStatus(.dismissed, of: task) } }
                    } else {
                        Button("Open Again") { Task { await summaries.setStatus(.open, of: task) } }
                    }
                }
            }
            .popover(item: editing) { editing in
                TaskEditor(task: task, people: people, isTyping: editing == .someoneElse) { changed in
                    Task { await summaries.change(changed) }
                }
            }
            .accessibilityAction(named: Text("Edit…")) { editing.wrappedValue = canChange ? .task : nil }
    }
}

private struct TaskMovement: ViewModifier {
    let held: [UUID: TaskStatus]
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func body(content: Content) -> some View {
        content.animation(reducesMotion ? nil : .smooth(duration: 0.5), value: held)
    }
}

/// Changes what a task says, who does it and by when.
struct TaskEditor: View {
    let people: TaskPeople
    let save: (MeetingTask) -> Void
    @State private var task: MeetingTask
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var isTyping: Bool
    @State private var typed: String
    @FocusState private var isNaming: Bool
    @Environment(\.dismiss) private var dismiss

    /// - Parameter isTyping: starts with a field for the name instead of the list.
    init(task: MeetingTask, people: TaskPeople, isTyping: Bool = false, save: @escaping (MeetingTask) -> Void) {
        self.people = people
        self.save = save
        _task = State(initialValue: task)
        _hasDate = State(initialValue: task.dueDate != nil)
        _date = State(initialValue: task.dueDate ?? Date())
        _isTyping = State(initialValue: isTyping)
        _typed = State(initialValue: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("What to do", text: $task.title, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
            HStack {
                Text("Who")
                Spacer()
                if isTyping {
                    TextField("Their name", text: $typed).textFieldStyle(.roundedBorder).frame(width: 180)
                        .focused($isNaming).onAppear { isNaming = true }
                } else {
                    Picker("Who", selection: $task.assignee) {
                        Text("Me").tag(Assignee.me)
                        ForEach(people.speakers) { speaker in
                            Text(verbatim: speaker.displayName)
                                .tag(Assignee.speaker(speaker.id, name: speaker.displayName))
                        }
                        ForEach(others, id: \.self) { name in
                            Text(verbatim: name).tag(Assignee.other(name))
                        }
                        Text("Nobody yet").tag(Assignee.nobody)
                    }
                    .labelsHidden().fixedSize()
                }
                Button(isTyping ? "Choose" : "Someone Else…") { isTyping.toggle() }
                    .buttonStyle(.plain).foregroundStyle(Color(.Theme.others))
            }
            HStack {
                Toggle("Due", isOn: $hasDate).toggleStyle(.checkbox)
                Spacer()
                DatePicker("Due", selection: $date, displayedComponents: .date).labelsHidden().disabled(!hasDate)
            }
            if let said = task.dueText {
                Text("It was said: “\(said)”").font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.regular)
                Button("Save") {
                    save(changed)
                    dismiss()
                }
                .buttonStyle(.main).keyboardShortcut(.defaultAction)
                .disabled(task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18).frame(width: 380).foregroundStyle(Color(.Theme.textPrimary))
    }

    /// Whoever has the task now is among them, even if the project does not know the name.
    private var others: [String] {
        if case .other(let name) = task.assignee, !people.known.contains(name) {
            return people.known + [name]
        }
        return people.known
    }

    private var changed: MeetingTask {
        var changed = task
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if isTyping, !name.isEmpty {
            changed.assignee = .other(name)
        }
        changed.isAssigneeSure = true
        let day = hasDate ? Calendar.current.startOfDay(for: date) : nil
        if day != task.dueDate {
            // What was said does not hold any more.
            changed.dueText = nil
        }
        changed.dueDate = day
        return changed
    }
}

/// The tasks of one meeting, the closed ones last.
struct MeetingTasks: View {
    /// The heading is one of the rows, so that a task keeps its row on the way past it.
    private enum Row: Identifiable {
        case task(MeetingTask, isClosed: Bool)
        case closedHeading

        var id: UUID? {
            if case .task(let task, _) = self { task.id } else { nil }
        }
    }

    let meeting: Meeting
    let summaries: SummaryCenter
    let speakers: SpeakerCenter
    let show: (TimeInterval) -> Void

    var body: some View {
        let tasks = summaries.tasks(of: meeting.id)
        if tasks.isEmpty {
            SummaryNote(
                symbol: "checkmark.square", title: "No tasks",
                detail: summaries.summaries[meeting.id] == nil
                    ? "They appear together with the summary." : "Nobody took anything on.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows(tasks)) { row in
                        switch row {
                        case .task(let task, let isClosed):
                            // Above the others on the way down.
                            taskRow(task).zIndex(isClosed ? 1 : 0)
                        case .closedHeading:
                            Text("Closed").fontWeight(.semibold).foregroundStyle(Color(.Theme.textSecondary))
                                .padding(.top, 24).padding(.bottom, 10)
                                .frame(maxWidth: .infinity, alignment: .leading).background(Color(.Theme.background))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .movesTasks(summaries)
            }
        }
    }

    private func rows(_ tasks: [MeetingTask]) -> [Row] {
        let open = tasks.filter { summaries.placed($0).status == .open }
        let closed = tasks.filter { summaries.placed($0).status != .open }
        return open.map { .task($0, isClosed: false) } + (closed.isEmpty ? [] : [.closedHeading])
            + closed.map { .task($0, isClosed: true) }
    }

    private func taskRow(_ task: MeetingTask) -> some View {
        VStack(spacing: 0) {
            TaskRow(
                task: task, summaries: summaries, people: TaskPeople(meeting, speakers, summaries), canChange: true,
                show: show
            )
            .padding(.vertical, 12)
            Divider().overlay(Color(.Theme.separator))
        }
        // Rows pass over each other.
        .background(Color(.Theme.background))
    }
}
