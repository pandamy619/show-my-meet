import SwiftUI

/// The strip of a meeting that is over: plays it, and a click or drag on it goes to that place.
struct PlaybackStrip: View {
    let meeting: Meeting
    let levels: MeetingLevels
    let lines: [TranscriptLine]
    let player: MeetingPlayer
    /// When the sound is deleted by itself.
    let deletedOn: Date?
    /// The project has a limit, so the sound may go earlier.
    let hasLimit: Bool
    /// Shows a place in the transcript.
    let show: (TimeInterval) -> Void
    @State private var dragged: TimeInterval?
    @State private var paused: TimeInterval?

    var body: some View {
        let canPlay = player.canPlay(meeting.id)
        HStack(alignment: .top, spacing: 14) {
            if canPlay {
                PlayPauseButton(isPlaying: player.isPlaying(meeting.id), action: toggle).padding(.top, 5)
            }
            VStack(alignment: .leading, spacing: 8) {
                MeetingStrip(levels: levels)
                    .overlay { if canPlay { track } }
                HStack(spacing: 16) {
                    if canPlay {
                        Text("\(MeetingClock.text(place)) of \(MeetingClock.text(length))").monospacedDigit()
                    }
                    StripLegend(app: meeting.app.name)
                    Spacer(minLength: 0)
                    note(canPlay)
                }
                .font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
        }
        .onDisappear { player.stop() }
    }

    private var length: TimeInterval { Double(max(levels.microphone.count, levels.app.count, 1)) }

    private var place: TimeInterval {
        dragged ?? (player.isPlaying(meeting.id) ? player.position : paused ?? 0)
    }

    private var track: some View {
        GeometryReader { space in
            Rectangle().fill(Color(.Theme.textPrimary)).frame(width: 2)
                .offset(x: space.size.width * min(1, place / length))
                .opacity(place > 0 || player.isPlaying(meeting.id) ? 1 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { dragged = time(at: $0.location.x, of: space.size.width) }
                        .onEnded { value in
                            dragged = nil
                            go(to: time(at: value.location.x, of: space.size.width))
                        })
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Place in the meeting"))
        .accessibilityValue(Text("\(MeetingClock.text(place)) of \(MeetingClock.text(length))"))
        .accessibilityAdjustableAction { direction in
            go(to: max(0, min(length, place + (direction == .increment ? 10 : -10))))
        }
    }

    private func time(at x: CGFloat, of width: CGFloat) -> TimeInterval {
        length * max(0, min(1, x / max(1, width)))
    }

    private func toggle() {
        if player.isPlaying(meeting.id) {
            paused = player.position
            player.pause()
        } else {
            player.play(meeting.id, from: paused ?? 0, lines: lines)
            paused = nil
        }
    }

    private func go(to time: TimeInterval) {
        if player.isPlaying(meeting.id) {
            player.play(meeting.id, from: time, lines: lines)
        } else {
            paused = time
        }
        show(time)
    }

    @ViewBuilder private func note(_ canPlay: Bool) -> some View {
        if !canPlay {
            Text("The sound was deleted")
        } else if let deletedOn {
            let day = deletedOn.formatted(.dateTime.day().month(.wide))
            if hasLimit {
                Text("The sound is kept until \(day) at the latest")
            } else {
                Text("The sound is kept until \(day)")
            }
        }
    }
}

private struct PlayPauseButton: View {
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.title3)
                .frame(width: 44, height: 44).background(Color(.Theme.controlFill), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? Text("Pause") : Text("Play the meeting"))
    }
}

/// The time of a line. A click plays the meeting from there; the button beside it plays only the line.
struct LineTime: View {
    let line: TranscriptLine
    let meeting: UUID
    let lines: [TranscriptLine]
    let player: MeetingPlayer
    let isHovered: Bool

    var body: some View {
        let isHeard = player.line == line.id
        HStack(spacing: 6) {
            Button {
                player.toggle(line, of: meeting)
            } label: {
                Image(systemName: isHeard ? "stop.fill" : "play.fill").font(.caption)
                    .frame(width: 22, height: 22).background(Color(.Theme.controlFill), in: .circle)
                    .contentShape(.circle)
            }
            .opacity(isHovered || isHeard ? 1 : 0)
            .help(Text("Listen to this line"))
            .accessibilityLabel(isHeard ? Text("Stop") : Text("Listen to this line"))
            Button {
                player.play(meeting, from: line.phrase.start, lines: lines)
            } label: {
                Text(verbatim: MeetingClock.text(line.phrase.start)).monospacedDigit()
                    .foregroundStyle(isHovered ? Color(.Theme.others) : Color(.Theme.textSecondary))
            }
            .help(Text("Play the meeting from here"))
        }
        .buttonStyle(.plain)
    }
}
