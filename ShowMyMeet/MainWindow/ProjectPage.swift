import SwiftUI

struct PageHeader<Title: View, Subtitle: View, Actions: View>: View {
    @ViewBuilder let title: Title
    @ViewBuilder let subtitle: Subtitle
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                title.font(.title.bold()).lineLimit(1)
                subtitle.foregroundStyle(Color(.Theme.textSecondary))
            }
            Spacer(minLength: 16)
            actions
        }
    }
}

/// The name of a project, changed by a click. The inbox has no name of its own.
struct ProjectName: View {
    let project: Project
    let library: LibraryModel

    var body: some View {
        if project.isInbox {
            Text(project.displayName)
        } else {
            EditableText(text: project.name, help: "Rename the project") { name in
                Task { await library.rename(project, to: name) }
            }
            .id(project.id)
        }
    }
}

struct ProjectPage: View {
    let project: Project
    let recorder: RecordingCoordinator
    let library: LibraryModel
    let speakers: SpeakerCenter
    let player: VoicePlayer
    @Binding var page: MainWindow.Page?
    @State private var isEditing = false

    var body: some View {
        let meetings = library.meetings(in: project.id)
        VStack(alignment: .leading, spacing: 18) {
            PageHeader {
                ProjectName(project: project, library: library)
            } subtitle: {
                meetings.isEmpty ? Text("No meetings") : Text("\(meetings.count) meetings")
            } actions: {
                Button("Project Settings…") { isEditing = true }.buttonStyle(.regular)
            }
            if meetings.isEmpty {
                empty
            } else {
                ScrollView {
                    RowGroup {
                        ForEach(meetings) { meeting in
                            Button {
                                page = .meeting(meeting.id)
                            } label: {
                                MeetingRow(meeting: meeting)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { MeetingActions(meeting: meeting, library: library) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 20)
        .deletesMeetings(library)
        .sheet(isPresented: $isEditing) {
            ProjectSettings(project: project, library: library, speakers: speakers, player: player)
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            MeetingStrip(levels: .empty).frame(width: 238).accessibilityHidden(true).padding(.bottom, 12)
            Text("No meetings yet").font(.title2.bold())
            Text("Start a call in any app: Show My Meet notices it. Or start a recording by hand.")
                .foregroundStyle(Color(.Theme.textSecondary)).multilineTextAlignment(.center).frame(maxWidth: 380)
            RecordAppMenu(recorder: recorder, library: library, project: project.isInbox ? nil : project.id)
                .menuStyle(.button).buttonStyle(.main).menuIndicator(.hidden).fixedSize().padding(.top, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MeetingRow: View {
    let meeting: Meeting

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(.title3).lineLimit(1)
                Text(meeting.startedAt, format: .dateTime.weekday().day().month().hour().minute())
                    .font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
            Spacer()
            MeetingLength(meeting: meeting)
        }
        .contentShape(.rect)
    }
}

struct MeetingLength: View {
    let meeting: Meeting

    var body: some View {
        if meeting.wasInterrupted {
            Label("Interrupted", systemImage: "exclamationmark.triangle").foregroundStyle(Color(.Theme.alert))
        } else if let endedAt = meeting.endedAt {
            Text(verbatim: MeetingClock.text(endedAt.timeIntervalSince(meeting.startedAt)))
                .monospacedDigit().foregroundStyle(Color(.Theme.textSecondary))
        }
    }
}

/// Moving and deleting a meeting.
struct MeetingActions: View {
    let meeting: Meeting
    let library: LibraryModel

    var body: some View {
        Menu("Move to") {
            ForEach(library.projects.filter { $0.id != meeting.projectID }) { project in
                Button(project.displayName) { Task { await library.move(meeting, to: project.id) } }
            }
        }
        Button("Delete…", role: .destructive) { library.meetingToDelete = meeting }
            .disabled(meeting.status == .draft || meeting.status == .recording)
    }
}
