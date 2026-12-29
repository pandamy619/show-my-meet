import SwiftUI

struct MeetingPage: View {
    let meeting: Meeting
    let recorder: RecordingCoordinator
    let library: LibraryModel
    let transcripts: TranscriptionCenter
    let speakers: SpeakerCenter
    let player: VoicePlayer
    @State private var saved: MeetingLevels?
    @State private var title = ""
    @State private var isRenaming = false
    @State private var speaker: UUID?
    @State private var isWide = true
    @State private var showsSpeakers = false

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
                    if hasSpeakers, !isWide {
                        Button("Speakers") { showsSpeakers = true }.buttonStyle(.regular)
                            .popover(isPresented: $showsSpeakers) { speakerPanel.frame(width: 320) }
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
            if let recording {
                VolumeSlider(recording: recording, recorder: recorder).frame(maxWidth: 420)
            }
            if recording != nil, recorder.recordings.count > 1 {
                SpeakingPicker(recorder: recorder).frame(maxWidth: 420)
            }
            HStack(alignment: .top, spacing: 20) {
                TranscriptView(
                    meeting: meeting, transcripts: transcripts, speakers: speakers,
                    highlighted: speaker.map { .speaker($0) })
                if hasSpeakers, isWide {
                    speakerPanel.frame(width: 320)
                }
            }
            if hasSpeakers {
                Text(
                    """
                    A name applies to all lines of a speaker. To give one line to someone else, click the name \
                    beside it.
                    """
                )
                .font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            } else if hasLiveSpeakers {
                Text("To name a speaker, click “Speaker 1” or another name beside a line.")
                    .font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 20)
        .onGeometryChange(for: Bool.self) {
            $0.size.width >= 900
        } action: {
            isWide = $0
        }
        .task(id: meeting.id) { await speakers.load(meeting.id) }
        .task(id: meeting.status) { saved = await library.levels(of: meeting) }
        .alert("Rename Meeting", isPresented: $isRenaming) {
            TextField("Name", text: $title)
            Button("Rename") { Task { await library.rename(meeting, to: title) } }
            Button("Cancel", role: .cancel) {}
        }
        .deletesMeetings(library)
    }

    /// Only once the meeting is over: until then speakers are preliminary.
    private var hasSpeakers: Bool { speakers.speakers[meeting.id]?.isEmpty == false }

    private var hasLiveSpeakers: Bool {
        transcripts.lines[meeting.id]?.contains { speakers.canNameLive($0, in: meeting.id) } ?? false
    }

    private var projectName: String {
        library.projects.first { $0.id == meeting.projectID }?.displayName ?? ""
    }

    private var speakerPanel: some View {
        SpeakerPanel(
            meeting: meeting, project: projectName, lines: transcripts.lines[meeting.id] ?? [], speakers: speakers,
            player: player, selected: $speaker)
    }

    private var subtitle: Text {
        let start = meeting.startedAt.formatted(.dateTime.day().month().hour().minute())
        return Text(verbatim: [projectName, meeting.app.name, start].filter { !$0.isEmpty }.joined(separator: ", "))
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
