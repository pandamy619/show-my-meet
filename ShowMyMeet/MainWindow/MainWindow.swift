import SwiftUI

struct MainWindow: View {
    static let id = "main"

    let recorder: RecordingCoordinator
    @Bindable var library: LibraryModel
    @State private var selected: UUID?
    @State private var newProject = ""
    @State private var isAddingProject = false

    var body: some View {
        NavigationSplitView {
            List(library.projects, selection: $selected) { project in
                Text(project.displayName).badge(library.meetings(in: project.id).count)
            }
            .toolbar {
                Button("New Project", systemImage: "plus") { isAddingProject = true }
            }
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                RecordingBar(recorder: recorder, library: library)
                if let project = library.projects.first(where: { $0.id == selected ?? library.inboxID }) {
                    ProjectDetail(project: project, library: library)
                }
            }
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
        .alert("The change was not saved", isPresented: $library.hasFailed) {}
    }
}

/// What is happening now: questions, recordings and whose call hears the microphone.
private struct RecordingBar: View {
    let recorder: RecordingCoordinator
    let library: LibraryModel

    var body: some View {
        VStack(alignment: .leading) {
            if let app = recorder.failedApp {
                Label("Cannot record \(app.name)", systemImage: "exclamationmark.triangle")
            }
            ForEach(recorder.questions) { question in
                HStack {
                    Text("Record the call in \(question.app.name)?")
                    Spacer()
                    Menu("Choose") { QuestionButtons(question: question, recorder: recorder, library: library) }
                        .fixedSize()
                }
            }
            ForEach(recorder.recordings) { recording in
                HStack {
                    Label(recording.app.source.name, systemImage: "record.circle")
                    Text(recording.startedAt, style: .timer).monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    if recorder.recordings.count > 1 {
                        Toggle(
                            "I am speaking here",
                            isOn: Binding(
                                get: { recorder.speakingIn == recording.id },
                                set: { _ in Task { await recorder.speak(in: recording.id) } }))
                    }
                    Button("Stop") { Task { await recorder.stop(recording.id) } }
                }
            }
        }
        .padding(recorder.recordings.isEmpty && recorder.questions.isEmpty && recorder.failedApp == nil ? 0 : 12)
    }
}

private struct ProjectDetail: View {
    let project: Project
    let library: LibraryModel
    @State private var name = ""
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var meetingToDelete: Meeting?

    var body: some View {
        List {
            ForEach(library.meetings(in: project.id)) { meeting in
                MeetingRow(meeting: meeting)
                    .contextMenu {
                        Menu("Move to") {
                            ForEach(library.projects.filter { $0.id != project.id }) { other in
                                Button(other.displayName) { Task { await library.move(meeting, to: other.id) } }
                            }
                        }
                        Button("Delete…", role: .destructive) { meetingToDelete = meeting }
                            .disabled(meeting.status == .draft || meeting.status == .recording)
                    }
            }
            if !library.rules(of: project.id).isEmpty {
                Section("Apps recorded to this project") {
                    ForEach(library.rules(of: project.id)) { rule in
                        HStack {
                            Text(rule.bundleID)
                            Spacer()
                            Button("Remove") { Task { await library.deleteRule(rule) } }
                        }
                    }
                }
            }
        }
        .overlay {
            if library.meetings(in: project.id).isEmpty {
                ContentUnavailableView("No meetings yet", systemImage: "person.wave.2")
            }
        }
        .navigationTitle(project.displayName)
        .toolbar {
            if !project.isInbox {
                Button("Rename…") {
                    name = project.name
                    isRenaming = true
                }
                Button("Delete Project…") { isDeleting = true }
            }
        }
        .alert("Rename Project", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Rename") { Task { await library.rename(project, to: name) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete the project? Its meetings move to the inbox.", isPresented: $isDeleting) {
            Button("Delete Project", role: .destructive) { Task { await library.delete(project) } }
        }
        .confirmationDialog(
            "Delete the meeting and its audio? This cannot be undone.",
            isPresented: Binding(get: { meetingToDelete != nil }, set: { if !$0 { meetingToDelete = nil } }),
            presenting: meetingToDelete
        ) { meeting in
            Button("Delete Meeting", role: .destructive) { Task { await library.delete(meeting) } }
        }
    }
}

private struct MeetingRow: View {
    let meeting: Meeting

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(meeting.title)
                Text(meeting.startedAt, format: .dateTime.day().month().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if meeting.wasInterrupted {
                Label("Interrupted", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else if let endedAt = meeting.endedAt {
                Text(
                    Duration.seconds(endedAt.timeIntervalSince(meeting.startedAt)),
                    format: .time(pattern: .minuteSecond)
                )
                .monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
