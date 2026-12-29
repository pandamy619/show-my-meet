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
    @State private var doubt: Doubt?
    @State private var familiar: Familiar?
    @State private var toDelete: Speaker?

    struct Merge {
        let from: Speaker
        let into: Speaker
        let lines: Int
    }

    /// A voice the app knows by another name.
    struct Familiar {
        let speaker: Speaker
        let voice: FamiliarVoice
    }

    /// A name whose voice in the project is another one.
    struct Doubt {
        let speaker: Speaker
        let name: String
        let remembersVoice: Bool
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
            toDelete.map { Text("Delete \($0.displayName) and everything they said?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), presenting: toDelete
        ) { speaker in
            Button("Delete", role: .destructive) {
                selected = nil
                Task { await speakers.delete(speaker, in: meeting.id) }
            }
        } message: { speaker in
            Text(
                """
                For a voice that does not belong to the meeting. Lines that go: \(count(speaker)). The recording \
                stays as it is. This cannot be undone.
                """)
        }
        .asksAboutFamiliarVoice(
            Binding(get: { familiar?.voice }, set: { if $0 == nil { familiar = nil } })
        ) { [familiar] asked, answer in
            guard let speaker = familiar?.speaker else {
                return
            }
            switch answer {
            case .known: name(speaker, asked.voice.name, remembersVoice: true, among: all)
            case .renamed: rename(asked.voice, to: asked.name, for: speaker)
            case .someoneElse: save(speaker, asked.name, remembersVoice: true)
            }
        }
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
        .confirmationDialog(
            doubt.map { Text("Is this the same \($0.name)?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { doubt != nil }, set: { if !$0 { doubt = nil } }), presenting: doubt
        ) { doubt in
            Button("The Same Person") { save(doubt.speaker, doubt.name, remembersVoice: doubt.remembersVoice) }
        } message: { _ in
            Text(
                """
                The voice is not like in the other meetings. If this is someone else, give them a name that differs, \
                for example with a surname.
                """)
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
                        candidates: speakers.candidates(for: speaker, in: meeting.id, project: meeting.projectID),
                        project: project, player: player, sample: sample(of: speaker),
                        isSelected: Binding(
                            get: { selected == speaker.id }, set: { selected = $0 ? speaker.id : nil }),
                        familiar: speaker.voiceID == nil ? familiarVoice(of: speaker)?.name : nil,
                        askWho: { askWho(speaker, speaker.name) },
                        name: { name(speaker, $0, remembersVoice: $1, among: all) },
                        removeName: { removeName(of: speaker) }, merge: { ask(speaker, into: $0) },
                        delete: { toDelete = speaker })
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
        if speaker.voiceID == nil, let voice = familiarVoice(of: speaker) {
            return Text("\(time), sounds like \(voice.name)")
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
        if remembersVoice, speakers.soundsUnlike(name, speaker, project: meeting.projectID) {
            doubt = Doubt(
                speaker: speaker, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                remembersVoice: remembersVoice)
            return
        }
        if remembersVoice, askWho(speaker, name) {
            return
        }
        save(speaker, name, remembersVoice: remembersVoice)
    }

    private func familiarVoice(of speaker: Speaker) -> KnownVoice? {
        speaker.name.isEmpty
            ? nil : speakers.familiarVoice(of: speaker, named: speaker.name, project: meeting.projectID)
    }

    /// - Returns: false when there is nothing to ask.
    @discardableResult
    private func askWho(_ speaker: Speaker, _ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let voice = speakers.familiarVoice(of: speaker, named: name, project: meeting.projectID) else {
            return false
        }
        familiar = Familiar(speaker: speaker, voice: FamiliarVoice(voice: voice, name: name))
        return true
    }

    private func rename(_ voice: KnownVoice, to name: String, for speaker: Speaker) {
        selected = nil
        Task {
            await speakers.rename(voice, to: name)
            await speakers.name(speaker, name, remembersVoice: true, in: meeting.id)
        }
    }

    private func save(_ speaker: Speaker, _ name: String, remembersVoice: Bool) {
        selected = nil
        Task { await speakers.name(speaker, name, remembersVoice: remembersVoice, in: meeting.id) }
    }

    private func removeName(of speaker: Speaker) {
        selected = nil
        Task { await speakers.removeName(of: speaker, in: meeting.id) }
    }

    private func ask(_ speaker: Speaker, into other: Speaker) {
        merge = Merge(from: speaker, into: other, lines: count(speaker))
    }

    private func count(_ speaker: Speaker) -> Int {
        lines.count { $0.author == .speaker(speaker.id) }
    }
}

extension Speaker {
    func isNamed(_ other: String) -> Bool {
        let other = other.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.isSameName(as: other)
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
    let candidates: [Candidate]
    let project: String
    let player: VoicePlayer
    let sample: VoiceSample?
    @Binding var isSelected: Bool
    /// The other name the app knows this voice by.
    let familiar: String?
    let askWho: () -> Void
    let name: (String, _ remembersVoice: Bool) -> Void
    let removeName: () -> Void
    let merge: (Speaker) -> Void
    let delete: () -> Void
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
                if familiar != nil, !isSelected {
                    Button("One Person?", action: askWho).buttonStyle(.regular)
                }
                if let sample {
                    PlayButton(id: speaker.id, sample: sample, player: player)
                }
            }
            if isSelected {
                editor
            }
        }
        .contextMenu { Button("Delete…", role: .destructive, action: delete) }
        .onChange(of: isSelected, initial: true) { newName = speaker.name }
    }

    @ViewBuilder private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Who is it?")
            TextField("Their name", text: $newName).textFieldStyle(.roundedBorder).labelsHidden().onSubmit(save)
        }
        CandidateList(candidates: candidates, typed: newName, current: speaker.name) { chosen in
            name(chosen, remembersVoice && speaker.print != nil)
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
        if !speaker.name.isEmpty {
            Button("Remove the Name", action: removeName)
                .buttonStyle(.plain).foregroundStyle(Color(.Theme.alert))
                .help(Text("The project also forgets what it learned of this voice here."))
        }
        Button("Not Part of the Meeting: Delete…", action: delete)
            .buttonStyle(.plain).foregroundStyle(Color(.Theme.alert))
            .help(Text("For voices in the background, such as a television or someone in the same room"))
    }

    private var isEmpty: Bool { newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func save() {
        if !isEmpty {
            name(newName, remembersVoice && speaker.print != nil)
        }
    }
}

/// The people of the project to choose from instead of typing. Whom the speaker sounds like comes first.
private struct CandidateList: View {
    private static let most = 5

    let candidates: [Candidate]
    /// Narrows the list down once the owner types.
    let typed: String
    let current: String
    let choose: (String) -> Void

    var body: some View {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let isTyping = !typed.isEmpty && !typed.isSameName(as: current)
        let shown = candidates.filter { !isTyping || $0.name.localizedCaseInsensitiveContains(typed) }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("People of the project").font(.callout).foregroundStyle(Color(.Theme.textSecondary))
                ForEach(shown.prefix(Self.most)) { candidate in
                    Button {
                        choose(candidate.name)
                    } label: {
                        row(candidate)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func row(_ candidate: Candidate) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: candidate.name).fontWeight(.semibold).lineLimit(1)
            Spacer()
            if candidate.soundsAlike {
                Label("The voice is alike", systemImage: "waveform").foregroundStyle(Color(.Theme.others))
            } else {
                Text("\(candidate.meetings) meetings").foregroundStyle(Color(.Theme.textSecondary))
            }
        }
        .font(.callout)
        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30)
        .background(
            candidate.soundsAlike ? Color(.Theme.othersTint) : Color(.Theme.controlFill), in: .rect(cornerRadius: 7)
        )
        .contentShape(.rect)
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
