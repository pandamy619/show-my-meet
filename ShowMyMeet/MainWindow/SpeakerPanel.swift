import SwiftUI

/// The speakers of a meeting that ended: how long each spoke, whose voice it is, and their names.
struct SpeakerPanel: View {
    let meeting: Meeting
    let project: String
    let lines: [TranscriptLine]
    let speakers: SpeakerCenter
    let player: VoicePlayer
    /// The speaker whose lines are highlighted.
    @Binding var selected: UUID?
    @State private var merge: Merge?

    struct Merge {
        let from: Speaker
        let into: Speaker
        let lines: Int
    }

    var body: some View {
        let all = speakers.speakers[meeting.id] ?? []
        // As tall as its rows, and scrolls only when they do not fit.
        ViewThatFits(in: .vertical) {
            rows(all)
            ScrollView { rows(all) }
        }
        .background(Color(.Theme.raised), in: .rect(cornerRadius: 14))
        .clipShape(.rect(cornerRadius: 14))
        .onDisappear { player.stop() }
        .confirmationDialog(
            merge.map { Text("Merge “\($0.from.displayName)” with “\($0.into.displayName)”?") }
                ?? Text(verbatim: ""),
            isPresented: Binding(get: { merge != nil }, set: { if !$0 { merge = nil } }), presenting: merge
        ) { merge in
            Button("Merge") {
                Task { await speakers.merge(merge.from, into: merge.into, in: meeting.id) }
                selected = nil
            }
        } message: { merge in
            Text("Lines that move: \(merge.lines). The other speakers do not change.")
        }
    }

    private func rows(_ all: [Speaker]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Speakers").fontWeight(.semibold).padding(14)
            row { SpeakerTitle(name: Text("Me"), color: Color(.Theme.me), detail: spoken(by: .me)) }
            ForEach(all) { speaker in
                row {
                    SpeakerRow(
                        speaker: speaker, others: all.filter { $0.id != speaker.id }, detail: detail(speaker),
                        suggestion: speakers.suggestion(for: speaker, in: meeting.id, project: meeting.projectID),
                        project: project, player: player, sample: sample(of: speaker),
                        isSelected: Binding(
                            get: { selected == speaker.id }, set: { selected = $0 ? speaker.id : nil }),
                        name: { name(speaker, $0, remembersVoice: $1, among: all) },
                        merge: { ask(speaker, into: $0) })
                }
                .background(selected == speaker.id ? Color(.Theme.othersTint) : .clear)
            }
        }
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(Color(.Theme.separator))
            content().padding(.horizontal, 14).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detail(_ speaker: Speaker) -> Text {
        let time = spoken(by: .speaker(speaker.id))
        if speaker.isRecognized {
            return Text("\(time), voice recognized")
        }
        if let name = speakers.suggestion(for: speaker, in: meeting.id, project: meeting.projectID) {
            return Text("\(time), sounds like \(name)")
        }
        return speaker.name.isEmpty ? Text("\(time), new voice") : time
    }

    private func spoken(by author: Author) -> Text {
        let seconds = lines.filter { $0.author == author }.reduce(0) { $0 + $1.phrase.end - $1.phrase.start }
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        let time = Duration.seconds(seconds).formatted(.units(allowed: units, width: .wide))
        return Text("\(time) of speech")
    }

    private func sample(of speaker: Speaker) -> VoiceSample? {
        VoiceSample(meeting: meeting.id, lines: lines.filter { $0.author == .speaker(speaker.id) })
            .flatMap { player.canPlay($0) ? $0 : nil }
    }

    private func name(_ speaker: Speaker, _ name: String, remembersVoice: Bool, among all: [Speaker]) {
        // Two speakers of one name are most likely one person the app took for two.
        if let same = all.first(where: { $0.id != speaker.id && $0.isNamed(name) }) {
            ask(speaker, into: same)
            return
        }
        selected = nil
        Task { await speakers.name(speaker, name, remembersVoice: remembersVoice, in: meeting.id) }
    }

    private func ask(_ speaker: Speaker, into other: Speaker) {
        merge = Merge(from: speaker, into: other, lines: lines.count { $0.author == .speaker(speaker.id) })
    }
}

extension Speaker {
    func isNamed(_ other: String) -> Bool {
        let other = other.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.localizedCaseInsensitiveCompare(other) == .orderedSame
    }
}

private struct SpeakerTitle: View {
    let name: Text
    let color: Color
    let detail: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            name.fontWeight(.semibold).foregroundStyle(color)
            detail.font(.callout).foregroundStyle(Color(.Theme.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SpeakerRow: View {
    let speaker: Speaker
    let others: [Speaker]
    let detail: Text
    let suggestion: String?
    let project: String
    let player: VoicePlayer
    let sample: VoiceSample?
    @Binding var isSelected: Bool
    let name: (String, _ remembersVoice: Bool) -> Void
    let merge: (Speaker) -> Void
    @State private var newName = ""
    @State private var remembersVoice = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    isSelected.toggle()
                } label: {
                    SpeakerTitle(
                        name: Text(verbatim: speaker.displayName), color: Color(.Theme.others), detail: detail
                    )
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                if let suggestion, !isSelected {
                    Button("This Is \(suggestion)") { name(suggestion, true) }.buttonStyle(.regular)
                }
                if let sample {
                    PlayButton(id: speaker.id, sample: sample, player: player)
                }
            }
            if isSelected {
                editor
            }
        }
        .onChange(of: isSelected, initial: true) { newName = speaker.name }
    }

    @ViewBuilder private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Who is it?")
            TextField("Their name", text: $newName).textFieldStyle(.roundedBorder).labelsHidden().onSubmit(save)
        }
        if speaker.print != nil {
            Toggle("Recognize this voice in meetings of the project “\(project)”", isOn: $remembersVoice)
                .toggleStyle(.checkbox).fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 8) {
            Button("Save", action: save).buttonStyle(.main).disabled(isEmpty)
            if !others.isEmpty {
                Menu("Merge with…") {
                    ForEach(others) { other in
                        Button(other.displayName) { merge(other) }
                    }
                }
                .menuStyle(.button).buttonStyle(.regular).menuIndicator(.hidden).fixedSize()
            }
        }
    }

    private var isEmpty: Bool { newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func save() {
        if !isEmpty {
            name(newName, remembersVoice && speaker.print != nil)
        }
    }
}

/// Plays a few seconds of a voice.
struct PlayButton: View {
    let id: UUID
    let sample: VoiceSample
    let player: VoicePlayer

    var body: some View {
        let isPlaying = player.playing == id
        Button {
            player.toggle(id, sample)
        } label: {
            Image(systemName: isPlaying ? "stop.fill" : "play.fill").font(.caption)
                .frame(width: 30, height: 30).background(Color(.Theme.controlFill), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? Text("Stop") : Text("Play the voice"))
    }
}

/// The name beside a line. After the meeting it is a menu that gives this one line to someone else.
struct AuthorName: View {
    let line: TranscriptLine
    let meeting: UUID
    let speakers: SpeakerCenter
    let canChange: Bool
    @State private var isHovered = false
    @State private var isAdding = false
    @State private var newName = ""

    var body: some View {
        if canChange {
            Menu {
                Section("Who said this line?") {
                    choice(Text("Me"), .me)
                    ForEach(speakers.speakers[meeting] ?? []) { speaker in
                        choice(Text(verbatim: speaker.displayName), .speaker(speaker.id))
                    }
                }
                Divider()
                Button("New Speaker…") { isAdding = true }
            } label: {
                HStack(spacing: 3) {
                    name
                    Image(systemName: "chevron.down").font(.caption2).opacity(isHovered ? 1 : 0)
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(isHovered ? Color(.Theme.controlFill) : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .padding(.horizontal, -6)
            // The menu reports its baseline without the padding of its label.
            .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 2 }
            .onHover { isHovered = $0 }
            .alert("New Speaker", isPresented: $isAdding) {
                TextField("Their name", text: $newName)
                Button("Add") {
                    let name = newName
                    newName = ""
                    Task { await speakers.setNewAuthor(name, of: line, in: meeting) }
                }
                Button("Cancel", role: .cancel) { newName = "" }
            }
        } else {
            name
        }
    }

    private var name: some View {
        let isMe = line.author == .me
        let text = isMe ? Text("Me") : speakers.name(of: line, in: meeting).map { Text(verbatim: $0) } ?? Text("Others")
        return text.fontWeight(.semibold).lineLimit(1)
            .foregroundStyle(isMe ? Color(.Theme.me) : Color(.Theme.others))
    }

    private func choice(_ name: Text, _ author: Author) -> some View {
        Toggle(
            isOn: Binding(
                get: { line.author == author },
                set: { if $0 { Task { await speakers.setAuthor(author, of: line, in: meeting) } } })
        ) { name }
    }
}
