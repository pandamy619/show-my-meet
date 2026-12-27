import AVFoundation
import SwiftUI

struct StatusSettings: View {
    let library: LibraryModel
    @State private var sizes: [UUID: Int64] = [:]
    @State private var projectToClear: Project?
    private let microphone = AVCaptureDevice.authorizationStatus(for: .audio)

    var body: some View {
        SettingsSection(title: "macOS permissions") {
            RowGroup {
                SettingsRow(title: "Microphone") { microphoneStatus }
                SettingsRow(
                    title: "Sound of apps",
                    detail: Text("macOS does not say whether it is allowed. It asks at the first recording.")
                ) {}
            }
        }
        SettingsSection(title: "Audio of meetings", note: "Only the sound is deleted. The meetings stay.") {
            RowGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: total.formatted(.byteCount(style: .file, spellsOutZero: false))).font(.title2.bold())
                        .monospacedDigit()
                    if total > 0 {
                        bar
                    }
                }
                ForEach(withAudio) { project in
                    HStack {
                        ProjectMark(project: project)
                        Text(project.displayName).lineLimit(1)
                        Spacer()
                        Text(verbatim: size(project)).monospacedDigit().foregroundStyle(Color(.Theme.textSecondary))
                        Button("Delete Audio…") { projectToClear = project }.buttonStyle(.regular)
                    }
                }
            }
        }
        .task { sizes = await library.audioSizes() }
        .confirmationDialog(
            question,
            isPresented: Binding(get: { projectToClear != nil }, set: { if !$0 { projectToClear = nil } }),
            presenting: projectToClear
        ) { project in
            Button("Delete Audio", role: .destructive) {
                Task {
                    await library.deleteAudio(of: project)
                    sizes = await library.audioSizes()
                }
            }
        } message: { _ in
            Text("The meetings stay. This cannot be undone.")
        }
    }

    private var question: Text {
        guard let project = projectToClear else {
            return Text(verbatim: "")
        }
        return Text("Delete \(size(project)) of audio of the project “\(project.displayName)”?")
    }

    private var total: Int64 { sizes.values.reduce(0, +) }
    private var withAudio: [Project] { library.projects.filter { sizes[$0.id, default: 0] > 0 } }

    private func size(_ project: Project) -> String {
        sizes[project.id, default: 0].formatted(.byteCount(style: .file, spellsOutZero: false))
    }

    private var bar: some View {
        GeometryReader { space in
            HStack(spacing: 2) {
                ForEach(withAudio) { project in
                    let share = Double(sizes[project.id, default: 0]) / Double(total)
                    RoundedRectangle(cornerRadius: 3).fill(project.color.color)
                        .frame(width: max(3, (space.size.width - 2 * Double(withAudio.count - 1)) * share))
                }
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var microphoneStatus: some View {
        switch microphone {
        case .authorized:
            Label("allowed", systemImage: "checkmark").foregroundStyle(Color(.Theme.success))
        case .notDetermined:
            Text("asked at the first recording").foregroundStyle(Color(.Theme.textSecondary))
        default:
            Label("not allowed", systemImage: "exclamationmark.triangle").foregroundStyle(Color(.Theme.alert))
        }
    }
}
