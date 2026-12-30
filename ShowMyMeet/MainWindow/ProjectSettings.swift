import SwiftUI

struct ProjectSettings: View {
    let project: Project
    let library: LibraryModel
    let speakers: SpeakerCenter
    let player: VoicePlayer
    @State private var name: String
    @State private var isDeleting = false
    @State private var setsLimit = false
    @Environment(\.dismiss) private var dismiss

    init(project: Project, library: LibraryModel, speakers: SpeakerCenter, player: VoicePlayer) {
        self.project = project
        self.library = library
        self.speakers = speakers
        self.player = player
        _name = State(initialValue: project.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Project “\(project.displayName)”").font(.title2.bold())
            // The inbox has neither a name nor a colour of its own.
            if !project.isInbox {
                looks
            }
            RowGroup {
                SettingsRow(
                    title: "Storage limit",
                    detail: Text("Beyond it the oldest sound is deleted")
                ) {
                    (project.audioLimit.map { Text(verbatim: $0.asSize) } ?? Text("No limit"))
                        .foregroundStyle(Color(.Theme.textSecondary))
                    Button("Set a Limit…") { setsLimit = true }.buttonStyle(.regular)
                }
            }
            KnownVoices(project: project, speakers: speakers, player: player)
            HStack {
                if !project.isInbox {
                    Button("Delete Project…", role: .destructive) { isDeleting = true }
                        .buttonStyle(.plain).foregroundStyle(Color(.Theme.alert))
                }
                Spacer()
                Button("Done") {
                    rename()
                    dismiss()
                }
                .buttonStyle(.main).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 620)
        .foregroundStyle(Color(.Theme.textPrimary))
        .background(Color(.Theme.panel))
        .sheet(isPresented: $setsLimit) { AudioLimitSheet(library: library, chosen: [project.id]) }
        .confirmationDialog(
            "Delete the project? Its meetings move to the inbox, the voices it knows are deleted.",
            isPresented: $isDeleting
        ) {
            Button("Delete Project", role: .destructive) {
                Task {
                    await library.delete(project)
                    await speakers.loadVoices()
                }
                dismiss()
            }
        }
    }

    private var looks: some View {
        RowGroup {
            HStack {
                Text("Name")
                Spacer()
                TextField("Name", text: $name).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 260)
                    .onSubmit(rename)
            }
            HStack(spacing: 14) {
                Text("Color")
                Spacer()
                ForEach(ProjectColor.allCases, id: \.self) { color in
                    swatch(color)
                }
            }
        }
    }

    private func swatch(_ color: ProjectColor) -> some View {
        Button {
            Task { await library.setColor(color, of: project) }
        } label: {
            Circle().fill(color.color).frame(width: 18, height: 18).padding(4)
                .overlay(Circle().strokeBorder(Color(.Theme.textPrimary), lineWidth: project.color == color ? 2 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(color.name))
        .accessibilityAddTraits(project.color == color ? .isSelected : [])
    }

    private func rename() {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !project.isInbox, !new.isEmpty, new != project.name else {
            name = project.name
            return
        }
        Task { await library.rename(project, to: new) }
    }
}
