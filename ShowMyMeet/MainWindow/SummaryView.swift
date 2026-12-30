import SwiftUI

/// What a meeting came to: the gist, decisions and open questions, and beside them the tasks.
struct SummaryView: View {
    let meeting: Meeting
    let summaries: SummaryCenter
    let speakers: SpeakerCenter
    let isWide: Bool
    /// Shows the line said at a time.
    let show: (TimeInterval) -> Void

    var body: some View {
        switch summaries.work[meeting.id] {
        case .running(let summary, let tasks):
            result(summary, tasks: tasks, isReady: false)
        case .waiting:
            SummaryNote(
                symbol: "hourglass", title: "The summary is in line",
                detail: "It is made after the calls that are recorded now and the summaries before it.")
        case .failed(let error):
            SummaryNote(
                symbol: "exclamationmark.triangle", title: "There is no summary",
                detail: error?.explanation ?? "Something went wrong. The transcript is safe."
            ) {
                Button("Try Again", action: make).buttonStyle(.main)
                SettingsLink { Text("Choose a Model…") }.buttonStyle(.regular)
            }
        case nil:
            if let summary = summaries.summaries[meeting.id] {
                result(summary, tasks: summaries.tasks(of: meeting.id), isReady: true)
            } else if summaries.models.selected == nil {
                SummaryNote(
                    symbol: "cpu", title: "A summary needs a language model",
                    detail:
                        """
                        The transcript is ready, you can read it now. Choose a model in Settings, then make the summary.
                        """
                ) {
                    SettingsLink { Text("Choose a Model…") }.buttonStyle(.main)
                }
            } else {
                SummaryNote(
                    symbol: "text.append", title: "No summary yet",
                    detail: "It takes about as many seconds as the meeting has remarks. You can go on working."
                ) {
                    Button("Make the Summary", action: make).buttonStyle(.main)
                }
            }
        }
    }

    private func make() {
        Task { await summaries.make(meeting.id) }
    }

    private func result(_ summary: MeetingSummary, tasks: [MeetingTask], isReady: Bool) -> some View {
        let summary = summary.named(speakers.speakers[meeting.id] ?? [])
        let open = tasks.filter { $0.status != .dismissed }
        return ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if isWide {
                    HStack(alignment: .top, spacing: 44) {
                        VStack(alignment: .leading, spacing: 28) {
                            gist(summary, isReady)
                            points(summary, isReady)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        taskLists(open, isReady).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    gist(summary, isReady)
                    taskLists(open, isReady)
                    points(summary, isReady)
                }
                footer(summary, isReady).font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private func gist(_ summary: MeetingSummary, _ isReady: Bool) -> some View {
        if summary.gist.isEmpty {
            GrayLines(isShown: !isReady)
        } else {
            Text(verbatim: summary.gist).font(.title2).lineSpacing(4).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func points(_ summary: MeetingSummary, _ isReady: Bool) -> some View {
        pointList("Decisions", summary.decisions, isReady)
        pointList("Open questions", summary.questions, isReady)
    }

    @ViewBuilder private func pointList(
        _ title: LocalizedStringKey, _ points: [MeetingSummary.Point], _ isReady: Bool
    ) -> some View {
        if !points.isEmpty || !isReady {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.title3.bold()).padding(.bottom, 10)
                if points.isEmpty {
                    Divider().overlay(Color(.Theme.separator)).padding(.bottom, 12)
                    GrayLines(isShown: true, count: 1)
                }
                ForEach(points, id: \.self) { point in
                    Divider().overlay(Color(.Theme.separator))
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(verbatim: point.text).font(.title3).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        TimeLink(time: point.start, show: show)
                    }
                    .padding(.vertical, 11)
                }
            }
        }
    }

    @ViewBuilder private func taskLists(_ tasks: [MeetingTask], _ isReady: Bool) -> some View {
        let (mine, others) = (tasks.filter { $0.assignee == .me }, tasks.filter { $0.assignee != .me })
        VStack(alignment: .leading, spacing: 24) {
            if !mine.isEmpty {
                taskList("Your tasks", mine, isReady).foregroundStyle(Color(.Theme.textPrimary))
                    .padding(18).background(Color(.Theme.meTint), in: .rect(cornerRadius: 14))
            }
            if !others.isEmpty {
                taskList("Tasks of others", others, isReady).padding(.horizontal, 18)
            } else if mine.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Tasks").font(.title3.bold())
                    if isReady {
                        Text("Nobody took anything on").foregroundStyle(Color(.Theme.textSecondary))
                    } else {
                        GrayLines(isShown: true, count: 2)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func taskList(_ title: LocalizedStringKey, _ tasks: [MeetingTask], _ isReady: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title3.bold())
                .foregroundStyle(tasks.first?.assignee == .me ? Color(.Theme.me) : Color(.Theme.textPrimary))
                .padding(.bottom, 10)
            ForEach(tasks) { task in
                Divider().overlay(Color(.Theme.separator))
                TaskRow(
                    task: task, summaries: summaries, people: TaskPeople(meeting, speakers, summaries),
                    canChange: isReady,
                    show: show
                )
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder private func footer(_ summary: MeetingSummary, _ isReady: Bool) -> some View {
        if isReady {
            Text("Made on this Mac by \(summary.model). It can be wrong: the time on the right leads to the line.")
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("\(summary.model) reads the transcript. You can go on working.")
            }
        }
    }
}

/// The time of a line, which leads to it.
struct TimeLink: View {
    let time: TimeInterval
    let show: (TimeInterval) -> Void

    var body: some View {
        Button {
            show(time)
        } label: {
            Text(verbatim: MeetingClock.text(time)).monospacedDigit().foregroundStyle(Color(.Theme.others))
        }
        .buttonStyle(.plain)
        .help(Text("Show the line in the transcript"))
        .accessibilityLabel(Text("Show the line at \(MeetingClock.text(time))"))
    }
}

/// Where text will be.
private struct GrayLines: View {
    let isShown: Bool
    var count = 3

    var body: some View {
        if isShown {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(0..<count, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 4).fill(Color(.Theme.controlFill)).frame(height: 14)
                        .padding(.trailing, index == count - 1 ? 120 : 0)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Why there is no summary, and what to do about it.
struct SummaryNote<Actions: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.largeTitle.weight(.light))
                .foregroundStyle(Color(.Theme.textSecondary)).padding(.bottom, 8)
            Text(title).font(.title2.bold())
            Text(detail).foregroundStyle(Color(.Theme.textSecondary)).multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 8) { actions }.padding(.top, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension SummaryNote where Actions == EmptyView {
    init(symbol: String, title: LocalizedStringKey, detail: LocalizedStringKey) {
        self.init(symbol: symbol, title: title, detail: detail) {}
    }
}
