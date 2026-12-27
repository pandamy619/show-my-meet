import SwiftUI

struct PageHeader<Actions: View>: View {
    let title: String
    let subtitle: Text
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title.bold()).lineLimit(1)
                subtitle.foregroundStyle(Color(.Theme.textSecondary))
            }
            Spacer(minLength: 16)
            actions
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
            PageHeader(
                title: project.displayName,
                subtitle: meetings.isEmpty ? Text("No meetings") : Text("\(meetings.count) meetings")
            ) {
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
            RecordAppMenu(recorder: recorder) { Text("Record an App…") }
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
