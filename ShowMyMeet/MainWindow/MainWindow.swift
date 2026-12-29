import SwiftUI

struct MainWindow: View {
    enum Page: Hashable {
        case project(UUID)
        case meeting(UUID)
        case tasks(UUID)
        case allTasks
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
        case .allTasks:
            TasksPage(project: nil, library: library, summaries: summaries, speakers: speakers, show: showLine)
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
