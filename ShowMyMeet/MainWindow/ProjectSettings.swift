import SwiftUI

struct ProjectSettings: View {
    let project: Project
    let library: LibraryModel
    @State private var name: String
    @State private var isDeleting = false
    @Environment(\.dismiss) private var dismiss

    init(project: Project, library: LibraryModel) {
        self.project = project
        self.library = library
        _name = State(initialValue: project.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Project “\(project.name)”").font(.title2.bold())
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
            HStack {
                Button("Delete Project…", role: .destructive) { isDeleting = true }
                    .buttonStyle(.plain).foregroundStyle(Color(.Theme.alert))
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
        .confirmationDialog("Delete the project? Its meetings move to the inbox.", isPresented: $isDeleting) {
            Button("Delete Project", role: .destructive) {
                Task { await library.delete(project) }
                dismiss()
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
        guard !new.isEmpty, new != project.name else {
            name = project.name
            return
        }
        Task { await library.rename(project, to: new) }
    }
}
