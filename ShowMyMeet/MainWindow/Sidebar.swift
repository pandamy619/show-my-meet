import SwiftUI

/// The projects with their meetings. A meeting is dragged onto a project to move it there.
struct Sidebar: View {
    let recorder: RecordingCoordinator
    let library: LibraryModel
    let summaries: SummaryCenter
    @Binding var page: MainWindow.Page?
    @State private var collapsed: Set<UUID> = []
    @State private var isAddingProject = false
    @State private var newProject = ""
    /// The project a dragged meeting is over.
    @State private var target: UUID?

    /// Puts a project's rows to the right of its name, not under its mark.
    private static let nesting: CGFloat = 32

    var body: some View {
        let tasks = summaries.tasks(in: library.meetings)
        List(selection: $page) {
            if !tasks.isEmpty {
                tasksRow("All Tasks", tasks).tag(MainWindow.Page.allTasks)
            }
            if !recorder.recordings.isEmpty {
                Section("Happening now") {
                    ForEach(recorder.recordings) { recording in
                        nowRow(recording).draggable(MeetingDrag(id: recording.id))
                            .tag(MainWindow.Page.meeting(recording.id))
                    }
                }
            }
            Section {
                ForEach(library.projects) { project in
                    projectRow(project)
                }
            } header: {
                HStack {
                    Text("Projects")
                    Spacer()
                    Button("New Project", systemImage: "plus") { isAddingProject = true }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Label("Sound stays on this Mac", systemImage: "lock")
                .font(.callout).foregroundStyle(Color(.Theme.textSecondary))
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
        .alert("New Project", isPresented: $isAddingProject) {
            TextField("Name", text: $newProject)
            Button("Create") {
                let name = newProject
                newProject = ""
                Task { await library.createProject(name: name) }
            }
            Button("Cancel", role: .cancel) { newProject = "" }
        }
    }

    private func tasksRow(_ title: LocalizedStringKey, _ tasks: [MeetingTask]) -> some View {
        Label(title, systemImage: "checkmark.square").badge(tasks.count { $0.status == .open })
    }

    private func nowRow(_ recording: ActiveRecording) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Color(.Theme.alert)).frame(width: 8, height: 8).accessibilityLabel(Text("Recording"))
            Text(library.meetings.first { $0.id == recording.id }?.title ?? recording.app.source.name).lineLimit(1)
            Spacer()
            RecordingClock(recording: recording, recorder: recorder) { Text(verbatim: $0) }
                .foregroundStyle(Color(.Theme.textSecondary))
        }
    }

    @ViewBuilder private func projectRow(_ project: Project) -> some View {
        let live = Set(recorder.recordings.map(\.id))
        let meetings = library.meetings(in: project.id).filter { !live.contains($0.id) }
        let label = Label {
            Text(project.displayName)
        } icon: {
            ProjectMark(project: project)
        }
        .modifier(DropTarget(project: project.id, library: library, target: $target))
        if meetings.isEmpty {
            label.tag(MainWindow.Page.project(project.id))
        } else {
            DisclosureGroup(
                isExpanded: Binding(
                    get: { !collapsed.contains(project.id) },
                    set: { if $0 { collapsed.remove(project.id) } else { collapsed.insert(project.id) } })
            ) {
                let tasks = summaries.tasks(in: meetings)
                if !tasks.isEmpty {
                    tasksRow("Tasks", tasks)
                        .padding(.leading, Self.nesting)
                        .modifier(DropTarget(project: project.id, library: library, target: $target))
                        .tag(MainWindow.Page.tasks(project.id))
                    // The tasks are of all the meetings below, not one more of them.
                    Text("Meetings").font(.callout).foregroundStyle(Color(.Theme.textSecondary))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.leading, Self.nesting)
                        .modifier(DropTarget(project: project.id, library: library, target: $target))
                        .selectionDisabled()
                }
                ForEach(meetings) { meeting in
                    HStack {
                        Text(meeting.title).lineLimit(1)
                        Spacer()
                        Text(meeting.startedAt, format: .dateTime.day().month(.abbreviated))
                            .foregroundStyle(Color(.Theme.textSecondary))
                    }
                    .padding(.leading, Self.nesting)
                    .draggable(MeetingDrag(id: meeting.id))
                    .modifier(DropTarget(project: project.id, library: library, target: $target))
                    .tag(MainWindow.Page.meeting(meeting.id))
                }
            } label: {
                label.badge(project.isInbox ? meetings.count : 0).tag(MainWindow.Page.project(project.id))
            }
        }
    }
}

/// A row that takes a dragged meeting into its project. The whole project lights up, whichever row the pointer is over.
private struct DropTarget: ViewModifier {
    let project: UUID
    let library: LibraryModel
    @Binding var target: UUID?

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            .dropDestination(for: MeetingDrag.self) { items, _ in
                Task { await library.drop(items, on: project) }
                return true
            } isTargeted: { isOver in
                if isOver {
                    target = project
                } else if target == project {
                    target = nil
                }
            }
            // None the rest of the time: a background of its own would hide which row is selected.
            .listRowBackground(target == project ? highlight : nil)
    }

    private var highlight: some View {
        RoundedRectangle(cornerRadius: 7).fill(Color(.Theme.selection)).padding(.horizontal, 10)
    }
}
