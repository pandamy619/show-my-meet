import SwiftUI

/// All tasks of a project, from all its meetings, or of every project.
struct TasksPage: View {
    /// nil: every project.
    let project: Project?
    let library: LibraryModel
    let summaries: SummaryCenter
    let speakers: SpeakerCenter
    /// Shows a line of a meeting.
    let show: (TimeInterval, _ meeting: UUID) -> Void
    @State private var filter = TaskFilter()
    @State private var export: MarkdownFile?

    var body: some View {
        let meetings = project.map { library.meetings(in: $0.id) } ?? library.meetings
        let name = project?.displayName ?? String(localized: "All projects")
        let all = summaries.tasks(in: meetings)
        let shown = all.filter { filter.allows(summaries.placed($0)) }.sorted(by: MeetingTask.order)
        VStack(alignment: .leading, spacing: 18) {
            PageHeader {
                Text(project == nil ? "All Tasks" : "Tasks")
            } subtitle: {
                Text("\(name), from all meetings")
            } actions: {
                Button("Export to Markdown…", systemImage: "square.and.arrow.up") {
                    let titles = meetings.map { meeting in
                        let place = [projectName(of: meeting), meeting.title].compactMap(\.self)
                        return (meeting.id, place.joined(separator: ", "))
                    }
                    export = MarkdownFile(
                        name: MarkdownExport.fileName("\(String(localized: "Tasks")) \(name)"),
                        text: MarkdownExport.tasks(
                            shown, project: name, titles: Dictionary(uniqueKeysWithValues: titles)))
                }
                .buttonStyle(.regular).disabled(shown.isEmpty)
                .help(Text("Saves the tasks that are shown"))
            }
            filters(all)
            if shown.isEmpty {
                Text(filter.isClosed ? "Nothing is closed" : "No open tasks").font(.title2.bold())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 0) {
                        GridRow {
                            Text("Task")
                            Text("Who")
                            Text("Due")
                            Text("From")
                        }
                        .foregroundStyle(Color(.Theme.textSecondary)).padding(.bottom, 10)
                        ForEach(shown) { task in
                            Divider().overlay(Color(.Theme.separator))
                            let meeting = meetings.first { $0.id == task.meetingID }
                            TaskTableRow(
                                task: task, meeting: meeting, project: meeting.flatMap(projectName),
                                summaries: summaries, speakers: speakers, show: show
                            )
                            // Gone before the next row is in its place.
                            .transition(
                                .asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.12))))
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
        }
        .movesTasks(summaries)
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 20)
        .task(id: project?.id) { await summaries.loadTasks() }
        .exportsMarkdown($export, library)
    }

    /// Tells the projects apart where the tasks are of all of them.
    private func projectName(of meeting: Meeting) -> String? {
        project == nil ? library.projects.first { $0.id == meeting.projectID }?.displayName : nil
    }

    private func filters(_ all: [MeetingTask]) -> some View {
        let open = all.filter { $0.status == .open }
        return HStack(spacing: 8) {
            FilterChip(title: Text("Open \(open.count)"), isOn: !filter.isClosed) { filter.isClosed = false }
            FilterChip(title: Text("Closed"), isOn: filter.isClosed) { filter.isClosed = true }
            Divider().frame(height: 18).padding(.horizontal, 4)
            FilterChip(title: Text("Mine \(open.count { $0.assignee == .me })"), isOn: filter.assignee == .me) {
                filter.assignee = filter.assignee == .me ? nil : .me
            }
            Menu {
                Button("Anyone") { filter.assignee = nil }
                Divider()
                ForEach(assignees(all), id: \.self) { person in
                    Button(person.shown) { filter.assignee = person }
                }
            } label: {
                let person = filter.assignee.flatMap { $0 == .me ? nil : $0 }
                FilterLabel(
                    title: person.map { Text(verbatim: $0.shown) } ?? Text("Who"), isOn: person != nil, isMenu: true)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    /// Everyone but the owner, each once.
    private func assignees(_ tasks: [MeetingTask]) -> [Assignee] {
        tasks.map(\.assignee).reduce(into: []) { people, person in
            if person != .me, !people.contains(where: { $0.isSame(as: person) }) {
                people.append(person)
            }
        }.sorted { $0.shown < $1.shown }
    }
}

struct TaskFilter: Equatable {
    /// Closed and dismissed ones instead of the open.
    var isClosed = false
    /// nil: anyone.
    var assignee: Assignee?

    func allows(_ task: MeetingTask) -> Bool {
        (task.status != .open) == isClosed && assignee.map { $0.isSame(as: task.assignee) } ?? true
    }
}

extension SummaryCenter {
    func tasks(in meetings: [Meeting]) -> [MeetingTask] {
        let ids = Set(meetings.map(\.id))
        return tasks.filter { ids.contains($0.meetingID) }
    }
}

private struct TaskTableRow: View {
    let task: MeetingTask
    let meeting: Meeting?
    /// The name of the project, where it is not clear.
    let project: String?
    let summaries: SummaryCenter
    let speakers: SpeakerCenter
    let show: (TimeInterval, _ meeting: UUID) -> Void
    @State private var editing: TaskEditing?

    var body: some View {
        let people = TaskPeople(meeting, speakers, summaries)
        GridRow {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                TaskCheckbox(task: task, summaries: summaries)
                TaskTitle(task: task)
                Spacer(minLength: 0)
            }
            AssigneeMenu(task: task, summaries: summaries, people: people, editing: $editing).fontWeight(.semibold)
                .foregroundStyle(task.assignee == .me ? Color(.Theme.me) : Color(.Theme.others))
                .frame(maxWidth: 160, alignment: .leading)
            due
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: meeting?.title ?? "").lineLimit(1)
                HStack(spacing: 8) {
                    Button {
                        show(task.start, task.meetingID)
                    } label: {
                        Text("line \(MeetingClock.text(task.start))").monospacedDigit().foregroundStyle(
                            Color(.Theme.others))
                    }
                    .buttonStyle(.plain).fixedSize()
                    if let project {
                        Text(verbatim: project).lineLimit(1).foregroundStyle(Color(.Theme.textSecondary))
                    }
                }
            }
            .frame(maxWidth: 220, alignment: .leading)
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
        .taskEditing(task, summaries, people, editing: $editing)
        .task(id: task.meetingID) {
            // For the people to choose from.
            if speakers.speakers[task.meetingID] == nil {
                await speakers.load(task.meetingID)
            }
        }
    }

    private var due: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let date = task.dueDate {
                Text(date, format: .dateTime.day().month(.wide))
                if task.isOverdue(Date()) {
                    Text("overdue").foregroundStyle(Color(.Theme.alert))
                } else if let said = task.dueText {
                    Text(verbatim: "«\(said)»").foregroundStyle(Color(.Theme.textSecondary))
                }
            } else {
                Text("No date")
                if let said = task.dueText {
                    Text(verbatim: "«\(said)»").foregroundStyle(Color(.Theme.textSecondary))
                }
            }
        }
        .frame(maxWidth: 160, alignment: .leading)
    }
}

private struct FilterChip: View {
    let title: Text
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { FilterLabel(title: title, isOn: isOn) }.buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct FilterLabel: View {
    let title: Text
    let isOn: Bool
    var isMenu = false

    var body: some View {
        HStack(spacing: 6) {
            title.fontWeight(.semibold).monospacedDigit()
            if isMenu {
                Image(systemName: "chevron.down").font(.caption)
            }
        }
        .foregroundStyle(isOn ? Color(.Theme.background) : Color(.Theme.textPrimary))
        .padding(.horizontal, 14).frame(minHeight: 30)
        .background(isOn ? Color(.Theme.textPrimary) : .clear, in: .capsule)
        .overlay(Capsule().strokeBorder(Color(.Theme.separator), lineWidth: isOn ? 0 : 1))
        .contentShape(.capsule)
    }
}
