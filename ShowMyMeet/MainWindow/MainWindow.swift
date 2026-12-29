import SwiftUI

struct MainWindow: View {
    enum Page: Hashable {
        case project(UUID)
        case meeting(UUID)
        case tasks(UUID)
    }

    static let id = "main"

    let recorder: RecordingCoordinator
    let transcripts: TranscriptionCenter
    let speakers: SpeakerCenter
    let summaries: SummaryCenter
    let player: VoicePlayer
    @Bindable var library: LibraryModel
    @State var page: Page?
    /// A line to show in the meeting that is open.
    @State private var line: TimeInterval?

    var body: some View {
        NavigationSplitView {
            Sidebar(recorder: recorder, library: library, summaries: summaries, page: $page)
                .navigationSplitViewColumnWidth(min: 220, ideal: 256, max: 360)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(.Theme.background))
        }
        .foregroundStyle(Color(.Theme.textPrimary))
        .frame(minWidth: 960, minHeight: 600)
        .navigationTitle("Show My Meet")
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .alert("The change was not saved", isPresented: $library.hasFailed) {}
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .meeting(let id):
            if let meeting = library.meetings.first(where: { $0.id == id }) {
                MeetingPage(
                    meeting: meeting, recorder: recorder, library: library, transcripts: transcripts,
                    speakers: speakers, summaries: summaries, player: player, line: $line
                ).id(id)
            } else {
                projectPage(library.inboxID)
            }
        case .project(let id):
            projectPage(id)
        case .tasks(let id):
            if let project = library.projects.first(where: { $0.id == id }) {
                TasksPage(
                    project: project, library: library, summaries: summaries, speakers: speakers, show: showLine
                ).id(id)
            }
        case nil:
            projectPage(library.inboxID)
        }
    }

    private func showLine(_ time: TimeInterval, in meeting: UUID) {
        page = .meeting(meeting)
        line = time
    }

    @ViewBuilder private func projectPage(_ id: UUID?) -> some View {
        if let project = library.projects.first(where: { $0.id == id }) {
            ProjectPage(
                project: project, recorder: recorder, library: library, speakers: speakers, player: player,
                page: $page)
        }
    }
}

private struct Sidebar: View {
    let recorder: RecordingCoordinator
    let library: LibraryModel
    let summaries: SummaryCenter
    @Binding var page: MainWindow.Page?
    @State private var collapsed: Set<UUID> = []
    @State private var isAddingProject = false
    @State private var newProject = ""

    var body: some View {
        List(selection: $page) {
            if !recorder.recordings.isEmpty {
                Section("Happening now") {
                    ForEach(recorder.recordings) { recording in
                        nowRow(recording).tag(MainWindow.Page.meeting(recording.id))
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

    private func nowRow(_ recording: ActiveRecording) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Color(.Theme.alert)).frame(width: 8, height: 8).accessibilityLabel(Text("Recording"))
            Text(library.meetings.first { $0.id == recording.id }?.title ?? recording.app.source.name).lineLimit(1)
            Spacer()
            Text(verbatim: MeetingClock.text(recorder.now.timeIntervalSince(recording.startedAt)))
                .monospacedDigit().foregroundStyle(Color(.Theme.textSecondary))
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
                    Label("Tasks", systemImage: "checkmark.square").badge(tasks.count { $0.status == .open })
                        .tag(MainWindow.Page.tasks(project.id))
                }
                ForEach(meetings) { meeting in
                    HStack {
                        Text(meeting.title).lineLimit(1)
                        Spacer()
                        Text(meeting.startedAt, format: .dateTime.day().month(.abbreviated))
                            .foregroundStyle(Color(.Theme.textSecondary))
                    }
                    .tag(MainWindow.Page.meeting(meeting.id))
                }
            } label: {
                label.badge(project.isInbox ? meetings.count : 0).tag(MainWindow.Page.project(project.id))
            }
        }
    }
}
