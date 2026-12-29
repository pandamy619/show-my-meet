import SwiftUI

/// The name beside a line. After the meeting it is a menu that gives this one line to someone else; while the meeting
/// runs, one that names whoever is speaking.
struct AuthorName: View {
    let line: TranscriptLine
    let meeting: Meeting
    let speakers: SpeakerCenter
    /// Whether the speakers are settled.
    let canChange: Bool
    let isDraft: Bool
    @State private var isHovered = false
    @State private var isAdding = false
    @State private var newName = ""
    @State private var scope: Scope?
    @State private var familiar: FamiliarVoice?

    private struct Scope {
        let given: String
        let name: String
    }

    var body: some View {
        if canChange {
            Menu {
                Section("Who said this line?") {
                    choice(Text("Me"), .me)
                    ForEach(speakers.speakers[meeting.id] ?? []) { speaker in
                        choice(Text(verbatim: speaker.displayName), .speaker(speaker.id))
                    }
                }
                if !absent.isEmpty {
                    Section("People of the project") {
                        ForEach(absent) { person in
                            Button(person.name) { add(person.name) }
                        }
                    }
                }
                Divider()
                Button("New Speaker…") { isAdding = true }
            } label: {
                label
            }
            .modifier(NameMenu(isHovered: $isHovered))
            .alert("New Speaker", isPresented: $isAdding) {
                nameField(action: "Add", add)
            }
        } else if !isDraft, speakers.canNameLive(line, in: meeting.id) {
            Menu {
                let known = speakers.liveCandidates(for: line, in: meeting.id, project: meeting.projectID)
                if !known.isEmpty {
                    Section("Who is speaking?") {
                        ForEach(known) { person in
                            Button {
                                nameLive(person.name)
                            } label: {
                                if person.soundsAlike {
                                    Label(person.name, systemImage: "waveform")
                                } else {
                                    Text(verbatim: person.name)
                                }
                            }
                        }
                    }
                }
                Button("Another Name…") { isAdding = true }
                if speakers.liveSpeaker(of: line, in: meeting.id)?.name.isEmpty == false {
                    Divider()
                    Button("Remove the Name") { Task { await speakers.removeLiveName(of: line, in: meeting.id) } }
                }
            } label: {
                label
            }
            .modifier(NameMenu(isHovered: $isHovered))
            .alert("Who is speaking?", isPresented: $isAdding) {
                nameField(action: "Save") { typed in
                    nameLive(typed)
                }
            } message: {
                Text("The name applies to all lines of this voice, also the ones to come.")
            }
            .confirmationDialog(
                scope.map { Text("Who says the other lines of “\($0.given)”?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { scope != nil }, set: { if !$0 { scope = nil } }), presenting: scope
            ) { scope in
                Button("Still \(scope.given), only this line is \(scope.name)") {
                    nameLive(scope.name, onlyLine: true)
                }
                Button("Also \(scope.name)") { nameLive(scope.name, onlyLine: false) }
            } message: { _ in
                Text("The app takes them for one voice so far.")
            }
            .asksAboutFamiliarVoice($familiar) { asked, answer in
                Task {
                    if answer == .renamed {
                        await speakers.rename(asked.voice, to: asked.name)
                    }
                    await speakers.nameLive(
                        answer == .known ? asked.voice.name : asked.name, line, isSomeoneElse: answer == .someoneElse,
                        in: meeting.id)
                }
            }
        } else {
            name
        }
    }

    private var label: some View {
        HStack(spacing: 3) {
            name
            Image(systemName: "chevron.down").font(.caption2).opacity(isHovered ? 1 : 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(isHovered ? Color(.Theme.controlFill) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
    }

    @ViewBuilder private func nameField(action: LocalizedStringKey, _ use: @escaping (String) -> Void) -> some View {
        TextField("Their name", text: $newName)
        Button(action) {
            use(newName)
            newName = ""
        }
        Button("Cancel", role: .cancel) { newName = "" }
    }

    /// A voice the owner named already is asked about: the first name was wrong, or the app takes two people for one.
    private func nameLive(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return
        }
        if let given = speakers.givenName(of: line, in: meeting.id), !given.isSameName(as: name) {
            scope = Scope(given: given, name: name)
        } else if let voice = familiarVoice(named: name) {
            familiar = FamiliarVoice(voice: voice, name: name)
        } else {
            nameLive(name, onlyLine: false)
        }
    }

    private func familiarVoice(named name: String) -> KnownVoice? {
        speakers.liveSpeaker(of: line, in: meeting.id).flatMap {
            speakers.familiarVoice(of: $0, named: name, project: meeting.projectID)
        }
    }

    private func nameLive(_ name: String, onlyLine: Bool) {
        Task { await speakers.nameLive(name, line, onlyLine: onlyLine, in: meeting.id) }
    }

    /// Known in the project, but not among the speakers of this meeting.
    private var absent: [Person] {
        let present = speakers.speakers[meeting.id] ?? []
        return speakers.peopleToChoose(in: meeting.projectID).filter { person in
            !present.contains { $0.isNamed(person.name) }
        }
    }

    private func add(_ name: String) {
        Task { await speakers.setNewAuthor(name, of: line, in: meeting.id) }
    }

    private var name: some View {
        let isMe = line.author == .me
        let text =
            isMe ? Text("Me") : speakers.name(of: line, in: meeting.id).map { Text(verbatim: $0) } ?? Text("Others")
        return text.fontWeight(.semibold).lineLimit(1)
            .foregroundStyle(isMe ? Color(.Theme.me) : Color(.Theme.others))
    }

    private func choice(_ name: Text, _ author: Author) -> some View {
        Toggle(
            isOn: Binding(
                get: { line.author == author },
                set: { if $0 { Task { await speakers.setAuthor(author, of: line, in: meeting.id) } } })
        ) { name }
    }
}

private struct NameMenu: ViewModifier {
    @Binding var isHovered: Bool

    func body(content: Content) -> some View {
        content
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .padding(.horizontal, -6)
            // The menu reports its baseline without the padding of its label.
            .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 2 }
            .onHover { isHovered = $0 }
    }
}
