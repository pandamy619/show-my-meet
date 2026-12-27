import SwiftUI

/// The transcript of a meeting. While the meeting runs it follows the speech until the owner scrolls away.
struct TranscriptView: View {
    let meeting: Meeting
    let transcripts: TranscriptionCenter
    @State private var isFollowing = true
    @State private var position = ScrollPosition(edge: .bottom)

    var body: some View {
        let lines = transcripts.lines[meeting.id] ?? []
        let drafts = (transcripts.drafts[meeting.id] ?? [:]).sorted { $0.value.start < $1.value.start }
        VStack(alignment: .leading, spacing: 0) {
            Text("Transcript").font(.title3.bold()).padding(.bottom, 8)
            Divider().overlay(Color(.Theme.separator))
            if lines.isEmpty, drafts.isEmpty {
                emptyText.foregroundStyle(Color(.Theme.textSecondary)).padding(.top, 16)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            TranscriptRow(track: line.track, phrase: line.phrase, isDraft: false)
                        }
                        ForEach(drafts, id: \.key) { track, phrase in
                            TranscriptRow(track: track, phrase: phrase, isDraft: true)
                        }
                    }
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
                Label(
                    "The transcript is not complete. The sound is safe: the app tries again when it next opens.",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(Color(.Theme.alert)).padding(.top, 10)
            }
        }
        .task(id: meeting.id) { await transcripts.load(meeting.id) }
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
    let track: Track
    let phrase: TranscriptPhrase
    let isDraft: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(verbatim: MeetingClock.text(phrase.start))
                .monospacedDigit().foregroundStyle(Color(.Theme.textSecondary)).frame(width: 52, alignment: .leading)
            Text(track == .microphone ? "Me" : "Others")
                .fontWeight(.semibold)
                .foregroundStyle(track == .microphone ? Color(.Theme.me) : Color(.Theme.others))
                .frame(width: 100, alignment: .leading)
            Text(verbatim: phrase.text)
                .font(.title3)
                .foregroundStyle(isDraft ? Color(.Theme.textSecondary) : Color(.Theme.textPrimary))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}
