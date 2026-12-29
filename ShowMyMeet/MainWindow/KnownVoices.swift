import SwiftUI

/// The voices a project recognizes in its meetings.
struct KnownVoices: View {
    let project: Project
    let speakers: SpeakerCenter
    let player: VoicePlayer
    @State private var samples: [UUID: VoiceSample] = [:]
    @State private var toDelete: KnownVoice?
    @State private var isDeletingAll = false
    @State private var toJoin: Twins?

    var body: some View {
        let voices = speakers.voices(of: project.id)
        VStack(alignment: .leading, spacing: 8) {
            Text("Known voices").fontWeight(.semibold)
            RowGroup {
                if voices.isEmpty {
                    Text("None yet. Give a speaker a name after a meeting, and the app knows the voice next time.")
                        .foregroundStyle(Color(.Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(voices) { row($0) }
                ForEach(speakers.twins(in: project.id)) { twins in
                    HStack(spacing: 12) {
                        Label(
                            "“\(twins.one.name)” and “\(twins.other.name)” sound like one person",
                            systemImage: "person.2.wave.2")
                        Spacer()
                        Button("Join…") { toJoin = twins }.buttonStyle(.regular)
                    }
                }
                if !voices.isEmpty {
                    Button("Delete All Voices…", role: .destructive) { isDeletingAll = true }
                        .buttonStyle(.plain).foregroundStyle(Color(.Theme.alert))
                }
            }
            if !voices.isEmpty {
                Text(
                    """
                    They are kept on this Mac only. Without them the app does not recognize speakers in new meetings; \
                    names in past ones stay.
                    """
                )
                .font(.callout).foregroundStyle(Color(.Theme.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: voices.map(\.id)) {
            samples = [:]
            for voice in voices {
                samples[voice.id] = await speakers.sample(of: voice.id, player)
            }
        }
        .onDisappear { player.stop() }
        .confirmationDialog(
            "Which name stays?", isPresented: Binding(get: { toJoin != nil }, set: { if !$0 { toJoin = nil } }),
            presenting: toJoin
        ) { twins in
            Button(twins.one.name) { Task { await speakers.rename(twins.other, to: twins.one.name) } }
            Button(twins.other.name) { Task { await speakers.rename(twins.one, to: twins.other.name) } }
        } message: { _ in
            Text("The other one is replaced by it in all meetings. Join only if it is one person.")
        }
        .confirmationDialog(
            toDelete.map { Text("Delete the voice “\($0.name)”?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), presenting: toDelete
        ) { voice in
            Button("Delete Voice", role: .destructive) { Task { await speakers.delete(voice) } }
        } message: { _ in
            Text("The app stops recognizing it. The name in past meetings stays.")
        }
        .confirmationDialog("Delete all voices of the project?", isPresented: $isDeletingAll) {
            Button("Delete All Voices", role: .destructive) { Task { await speakers.deleteVoices(of: project.id) } }
        } message: {
            Text("The app stops recognizing them. The names in past meetings stay.")
        }
    }

    private func row(_ voice: KnownVoice) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: voice.name)
                Text("\(voice.meetings) meetings").font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
            Spacer()
            if let sample = samples[voice.id] {
                PlayButton(id: voice.id, sample: sample, player: player)
            }
            Button("Delete the voice…", systemImage: "trash") { toDelete = voice }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color(.Theme.textSecondary))
        }
    }
}
