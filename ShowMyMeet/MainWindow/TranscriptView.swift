import SwiftUI

/// The transcript of a meeting. While the meeting runs it follows the speech until the owner scrolls away.
struct TranscriptView: View {
    let meeting: Meeting
    let transcripts: TranscriptionCenter
    let speakers: SpeakerCenter
    /// nil when there is no sound to listen to.
    var player: MeetingPlayer?
    /// Whose lines stand out.
    var highlighted: Author?
    /// Words that stand out.
    var search: WordSearch?
    /// The line of the search to show.
    var found: UUID?
    /// A line to show, by its time. nil once it is shown.
    @Binding var line: TimeInterval?
    @State private var marked: UUID?
    @State private var isFollowing = true
    /// Without an edge: an edge here wins over `defaultScrollAnchor`, and a finished meeting would open at its end.
    @State private var position = ScrollPosition(idType: UUID.self)

    var body: some View {
        let lines = transcripts.lines[meeting.id] ?? []
        let drafts = (transcripts.drafts[meeting.id] ?? [:]).sorted { $0.value.start < $1.value.start }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if speakers.running.contains(meeting.id) {
                    ProgressView().controlSize(.small)
                    Text("Telling the speakers apart").foregroundStyle(Color(.Theme.textSecondary))
                } else if transcripts.renewing.contains(meeting.id) {
                    ProgressView().controlSize(.small)
                    Text("A better speech model transcribes this again").foregroundStyle(Color(.Theme.textSecondary))
                }
            }
            .padding(.bottom, 8)
            if lines.isEmpty, drafts.isEmpty {
                emptyText.foregroundStyle(Color(.Theme.textSecondary)).padding(.top, 16)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            row(line)
                        }
                        ForEach(drafts, id: \.key) { track, phrase in
                            row(TranscriptLine(track: track, phrase: phrase), isDraft: true)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition($position)
                .defaultScrollAnchor(isRunning ? .bottom : .top, for: .initialOffset)
                .onScrollGeometryChange(for: Bool.self) { space in
                    space.contentOffset.y + space.containerSize.height >= space.contentSize.height - 40
                } action: { _, isAtEnd in
                    isFollowing = isAtEnd
                }
                .onChange(of: transcripts.drafts[meeting.id]) { follow() }
                .onChange(of: lines.count) { follow() }
                .overlay(alignment: .bottom) {
                    if isRunning, !isFollowing {
                        Button {
                            position.scrollTo(edge: .bottom)
                        } label: {
                            Label("To the last line", systemImage: "arrow.down")
                        }
                        .buttonStyle(.regular).padding(.bottom, 12)
                    }
                }
            }
            if transcripts.failed.contains(meeting.id) {
                warning("The transcript is not complete. The sound is safe: the app tries again when it next opens.")
            } else if speakers.failed.contains(meeting.id) {
                warning("The speakers could not be told apart. The app tries again when it next opens.")
            }
        }
        .task(id: meeting.id) { await transcripts.load(meeting.id) }
        .task(id: Target(line: line, isLoaded: !lines.isEmpty)) { await showLine(in: lines) }
        .task(id: found) {
            if let found {
                await scroll(to: found)
            }
        }
        .task(id: marked) {
            // Long enough to find it with the eyes.
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled {
                marked = nil
            }
        }
    }

    private struct Target: Equatable {
        let line: TimeInterval?
        let isLoaded: Bool
    }

    private func showLine(in lines: [TranscriptLine]) async {
        guard let line, let found = lines.last(where: { $0.phrase.start <= line + 0.01 }) ?? lines.first else {
            return
        }
        await scroll(to: found.id)
        marked = found.id
        self.line = nil
    }

    private func scroll(to line: UUID) async {
        // The list has to be laid out before it can scroll.
        try? await Task.sleep(for: .milliseconds(100))
        if !Task.isCancelled {
            isFollowing = false
            position.scrollTo(id: line, anchor: .center)
        }
    }

    private func row(_ line: TranscriptLine, isDraft: Bool = false) -> some View {
        TranscriptRow(
            line: line, meeting: meeting, lines: transcripts.lines[meeting.id] ?? [], speakers: speakers,
            player: isDraft ? nil : player, search: isDraft ? nil : search, isDraft: isDraft,
            isHighlighted: line.author == highlighted || line.id == marked || line.id == found)
    }

    private func warning(_ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Color(.Theme.alert)).padding(.top, 10)
    }

    private var isRunning: Bool { transcripts.running.contains(meeting.id) }

    private var emptyText: Text {
        if !transcripts.hasModel {
            return Text("This build of the app has no speech model")
        }
        return isRunning ? Text("Text appears here as people speak") : Text("Nothing was said")
    }

    private func follow() {
        if isRunning, isFollowing {
            position.scrollTo(edge: .bottom)
        }
    }
}

private struct TranscriptRow: View {
    let line: TranscriptLine
    let meeting: Meeting
    let lines: [TranscriptLine]
    let speakers: SpeakerCenter
    let player: MeetingPlayer?
    let search: WordSearch?
    let isDraft: Bool
    let isHighlighted: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            if let player {
                LineTime(line: line, meeting: meeting.id, lines: lines, player: player, isHovered: isHovered)
                    .frame(width: 84, alignment: .leading)
            } else {
                Text(verbatim: MeetingClock.text(line.phrase.start))
                    .monospacedDigit().foregroundStyle(Color(.Theme.textSecondary))
                    .frame(width: 52, alignment: .leading)
            }
            AuthorName(
                line: line, meeting: meeting, speakers: speakers,
                canChange: speakers.speakers[meeting.id]?.isEmpty == false, isDraft: isDraft
            )
            .frame(width: 100, alignment: .leading)
            Text(search?.marked(line.phrase.text) ?? AttributedString(line.phrase.text))
                .font(.title3)
                .foregroundStyle(isDraft ? Color(.Theme.textSecondary) : Color(.Theme.textPrimary))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9).padding(.horizontal, 10)
        .background(
            isHighlighted || player?.spoken == line.id ? Color(.Theme.othersTint) : .clear, in: .rect(cornerRadius: 8)
        )
        .padding(.horizontal, -10)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
    }
}
