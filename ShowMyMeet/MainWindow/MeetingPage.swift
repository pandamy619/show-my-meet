import SwiftUI

struct MeetingPage: View {
    enum Tab: CaseIterable {
        case transcript, summary, tasks
    }

    let meeting: Meeting
    let recorder: RecordingCoordinator
    let library: LibraryModel
    let transcripts: TranscriptionCenter
    let speakers: SpeakerCenter
    let summaries: SummaryCenter
    let player: VoicePlayer
    /// A line to show in the transcript, by its time. nil once it is shown.
    @Binding var line: TimeInterval?
    @State var tab = Tab.transcript
    @State private var asksAgain = false
    @State private var export: MarkdownFile?
    @State private var saved: MeetingLevels?
    @State private var title = ""
    @State private var isRenaming = false
    @State private var speaker: UUID?
    @State private var isWide = true
    @State private var showsSpeakers = false
    @State var typed = ""
    @State private var found = FoundLines()

    var body: some View {
        let recording = recorder.recordings.first { $0.id == meeting.id }
        VStack(alignment: .leading, spacing: 18) {
            PageHeader {
                EditableText(text: meeting.title, help: "Rename the meeting") { name in
                    Task { await library.rename(meeting, to: name) }
                }
            } subtitle: {
                subtitle
            } actions: {
                actions(recording)
            }
            if let question = recorder.questions.first(where: { $0.meetingID == meeting.id }) {
                KeepQuestion(question: question, recorder: recorder, library: library)
                    .padding(16).frame(maxWidth: 420, alignment: .leading)
                    .background(Color(.Theme.raised), in: .rect(cornerRadius: 14))
            }
            if let levels = recorder.levels[meeting.id] ?? saved {
                if recording == nil {
                    PlaybackStrip(
                        meeting: meeting, levels: levels, lines: transcripts.lines[meeting.id] ?? [],
                        player: player.meetings, deletedOn: AudioRetention.end(of: meeting, days: library.audioDays),
                        hasLimit: library.projects.first { $0.id == meeting.projectID }?.audioLimit != nil
                    ) { line = $0 }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        MeetingStrip(levels: levels)
                        StripLegend(app: meeting.app.name)
                    }
                }
            }
            if let recording {
                VolumeSlider(recording: recording, recorder: recorder).frame(maxWidth: 420)
            }
            if recording != nil, recorder.recordings.count > 1 {
                SpeakingPicker(recorder: recorder).frame(maxWidth: 420)
            }
            tabs
            switch tab {
            case .transcript: transcript
            case .summary where recording != nil, .tasks where recording != nil:
                Text("It appears after the meeting").foregroundStyle(Color(.Theme.textSecondary))
                Spacer()
            case .summary:
                SummaryView(meeting: meeting, summaries: summaries, speakers: speakers, isWide: isWide) { line = $0 }
            case .tasks:
                MeetingTasks(meeting: meeting, summaries: summaries, speakers: speakers) { line = $0 }
            }
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 20)
        .onGeometryChange(for: Bool.self) {
            $0.size.width >= 900
        } action: {
            isWide = $0
        }
        .onChange(of: line) {
            if line != nil {
                (tab, found.current) = (.transcript, nil)
            }
        }
        .onChange(of: typed) { if !typed.isEmpty { tab = .transcript } }
        .task(id: meeting.id) {
            await speakers.load(meeting.id)
            await summaries.load(meeting.id)
        }
        .task(id: meeting.status) { saved = await library.levels(of: meeting) }
        .alert("Rename Meeting", isPresented: $isRenaming) {
            TextField("Name", text: $title)
            Button("Rename") { Task { await library.rename(meeting, to: title) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Make the summary again?", isPresented: $asksAgain) {
            Button("Make Again") { Task { await summaries.make(meeting.id) } }
        } message: {
            Text("The text and the tasks are replaced. Tasks you changed, closed or dismissed stay as they are.")
        }
        .deletesMeetings(library)
        .exportsMarkdown($export, library)
    }

    private func actions(_ recording: ActiveRecording?) -> some View {
        HStack(spacing: 8) {
            if let recording {
                Button {
                    Task { await recorder.stop(meeting.id) }
                } label: {
                    Label {
                        RecordingClock(recording: recording, recorder: recorder) { Text("Stop \($0)") }
                    } icon: {
                        Image(systemName: "stop.fill")
                    }
                }
                .buttonStyle(.stop)
            } else {
                MeetingLength(meeting: meeting).frame(minHeight: 32)
            }
            if tab == .summary, canMakeAgain {
                Button("Make Again", systemImage: "arrow.clockwise") { asksAgain = true }.buttonStyle(.regular)
            }
            if tab == .transcript, hasSpeakers, !isWide {
                Button("Speakers") { showsSpeakers = true }.buttonStyle(.regular)
                    .popover(isPresented: $showsSpeakers) { speakerPanel.frame(width: 320) }
            }
            if tab == .summary, summaries.summaries[meeting.id] != nil {
                Button("Export to Markdown…", systemImage: "square.and.arrow.up", action: exportMeeting)
                    .buttonStyle(.main)
            }
            MeetingMenu(
                meeting: meeting, library: library, isRecording: recording != nil,
                rename: {
                    title = meeting.title
                    isRenaming = true
                }, export: exportMeeting
            )
            .equatable()
        }
    }

    private var canListen: Bool {
        !recorder.recordings.contains { $0.id == meeting.id } && player.meetings.canPlay(meeting.id)
    }

    private var canMakeAgain: Bool {
        summaries.summaries[meeting.id] != nil && summaries.work[meeting.id] == nil && summaries.models.selected != nil
    }

    private func exportMeeting() {
        Task {
            await transcripts.load(meeting.id)
            export = MarkdownFile(
                name: MarkdownExport.fileName(meeting.title, on: meeting.startedAt),
                text: MarkdownExport.meeting(
                    MeetingContent(
                        meeting: meeting, project: projectName, speakers: speakers.speakers[meeting.id] ?? [],
                        summary: summaries.summaries[meeting.id], tasks: summaries.tasks(of: meeting.id),
                        lines: transcripts.lines[meeting.id] ?? [])))
        }
    }

    private var tabs: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 28) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button {
                        tab = item
                    } label: {
                        VStack(spacing: 9) {
                            tabTitle(item)
                                .foregroundStyle(Color(tab == item ? .Theme.textPrimary : .Theme.textSecondary))
                            Rectangle().fill(tab == item ? Color(.Theme.textPrimary) : .clear).frame(height: 2)
                        }
                        .fixedSize().contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
                Spacer(minLength: 0)
                TranscriptSearch(lines: transcripts.lines[meeting.id] ?? [], typed: $typed, found: $found)
                    .padding(.top, -8)
            }
            Divider().overlay(Color(.Theme.separator))
        }
    }

    @ViewBuilder private func tabTitle(_ item: Tab) -> some View {
        let weight: Font.Weight = tab == item ? .semibold : .regular
        switch item {
        case .transcript: Text("Transcript").fontWeight(weight)
        case .summary: Text("Summary").fontWeight(weight)
        case .tasks:
            let open = summaries.tasks(of: meeting.id).count { $0.status == .open }
            HStack(spacing: 6) {
                Text("Tasks").fontWeight(weight)
                if open > 0 {
                    Text(verbatim: "\(open)").monospacedDigit()
                }
            }
        }
    }

    @ViewBuilder private var transcript: some View {
        HStack(alignment: .top, spacing: 20) {
            TranscriptView(
                meeting: meeting, transcripts: transcripts, speakers: speakers,
                player: canListen ? player.meetings : nil, highlighted: speaker.map { .speaker($0) },
                search: WordSearch(typed), found: found.current, line: $line)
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

    private var subtitle: some View {
        let start = meeting.startedAt.formatted(.dateTime.day().month().hour().minute())
        return HStack(spacing: 0) {
            if let project = library.projects.first(where: { $0.id == meeting.projectID }) {
                ProjectName(project: project, library: library)
                Text(verbatim: ", ")
            }
            Text(verbatim: "\(meeting.app.name), \(start)")
        }
        .lineLimit(1)
    }
}

/// The page is drawn anew twice a second while it records. A menu drawn anew closes its submenu under the pointer, so
/// this one is compared by what it shows and left alone while that is the same.
private struct MeetingMenu: View, @MainActor Equatable {
    let meeting: Meeting
    let library: LibraryModel
    let isRecording: Bool
    let rename: () -> Void
    let export: () -> Void

    static func == (one: Self, other: Self) -> Bool {
        one.meeting == other.meeting && one.isRecording == other.isRecording
    }

    var body: some View {
        Menu {
            Button("Rename…", action: rename)
            Button("Export to Markdown…", action: export).disabled(isRecording)
            MeetingActions(meeting: meeting, library: library)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button).buttonStyle(.regular).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(Text("More"))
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
