import SwiftUI

struct MeetingPage: View {
    let meeting: Meeting
    let recorder: RecordingCoordinator
    let library: LibraryModel
    let transcripts: TranscriptionCenter
    @State private var saved: MeetingLevels?
    @State private var title = ""
    @State private var isRenaming = false

    var body: some View {
        let recording = recorder.recordings.first { $0.id == meeting.id }
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: meeting.title, subtitle: subtitle) {
                HStack(spacing: 8) {
                    if let recording {
                        Button {
                            Task { await recorder.stop(meeting.id) }
                        } label: {
                            Label {
                                Text("Stop \(MeetingClock.text(recorder.now.timeIntervalSince(recording.startedAt)))")
                                    .monospacedDigit()
                            } icon: {
                                Image(systemName: "stop.fill")
                            }
                        }
                        .buttonStyle(.stop)
                    } else {
                        MeetingLength(meeting: meeting).frame(minHeight: 32)
                    }
                    Menu {
                        Button("Rename…") {
                            title = meeting.title
                            isRenaming = true
                        }
                        MeetingActions(meeting: meeting, library: library)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.button).buttonStyle(.regular).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(Text("More"))
                }
            }
            if let question = recorder.questions.first(where: { $0.meetingID == meeting.id }) {
                KeepQuestion(question: question, recorder: recorder, library: library)
                    .padding(16).frame(maxWidth: 420, alignment: .leading)
                    .background(Color(.Theme.raised), in: .rect(cornerRadius: 14))
            }
            if let levels = recorder.levels[meeting.id] ?? saved {
                VStack(alignment: .leading, spacing: 8) {
                    MeetingStrip(levels: levels)
                    StripLegend(app: meeting.app.name)
                }
            }
            if recording != nil, recorder.recordings.count > 1 {
                SpeakingPicker(recorder: recorder).frame(maxWidth: 420)
            }
            TranscriptView(meeting: meeting, transcripts: transcripts)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 20)
        .task(id: meeting.status) { saved = await library.levels(of: meeting) }
        .alert("Rename Meeting", isPresented: $isRenaming) {
            TextField("Name", text: $title)
            Button("Rename") { Task { await library.rename(meeting, to: title) } }
            Button("Cancel", role: .cancel) {}
        }
        .deletesMeetings(library)
    }

    private var subtitle: Text {
        let start = meeting.startedAt.formatted(.dateTime.day().month().hour().minute())
        let project = library.projects.first { $0.id == meeting.projectID }?.displayName ?? ""
        return Text(verbatim: [project, meeting.app.name, start].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

extension View {
    /// Asks before a meeting is deleted for good.
    func deletesMeetings(_ library: LibraryModel) -> some View {
        confirmationDialog(
            "Delete the meeting and its audio? This cannot be undone.",
            isPresented: Binding(
                get: { library.meetingToDelete != nil }, set: { if !$0 { library.meetingToDelete = nil } }),
            presenting: library.meetingToDelete
        ) { meeting in
            Button("Delete Meeting", role: .destructive) { Task { await library.delete(meeting) } }
        }
    }
}
