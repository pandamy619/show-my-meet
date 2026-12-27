import SwiftUI

/// The voices a project recognizes in its meetings.
struct KnownVoices: View {
    let project: Project
    let speakers: SpeakerCenter
    let player: VoicePlayer
    @State private var samples: [UUID: VoiceSample] = [:]
    @State private var toDelete: KnownVoice?
    @State private var isDeletingAll = false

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
