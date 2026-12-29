import SwiftUI

struct MenuBarIcon: View {
    let recorder: RecordingCoordinator?

    var body: some View {
        let state = recorder?.statusState ?? StatusImage.State()
        Image(nsImage: StatusImage.image(state))
            .accessibilityLabel(
                state.recordings == 0 ? Text("Show My Meet, not recording") : Text("Show My Meet, recording"))
    }
}

extension RecordingCoordinator {
    var statusState: StatusImage.State {
        let longest = recordings.map(\.startedAt).min()
        return StatusImage.State(
            recordings: recordings.count,
            time: longest.map { MeetingClock.text(now.timeIntervalSince($0)) }, hasQuestion: !questions.isEmpty)
    }

    var idleApps: [AudioApp] {
        apps.filter { app in !recordings.contains { $0.app.id == app.id } }
    }
}

/// The menu under the icon: questions about new calls, recordings, and the way to the windows.
struct MenuBarPanel: View {
    let recorder: RecordingCoordinator
    let library: LibraryModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(recorder.questions) { question in
                KeepQuestion(question: question, recorder: recorder, library: library)
                line
            }
            if let app = recorder.failedApp {
                Label("Cannot record \(app.name)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Color(.Theme.alert))
                line
            }
            if !recorder.recordings.isEmpty {
                ForEach(recorder.recordings) { recording in
                    RecordingRow(recording: recording, recorder: recorder, library: library)
                    VolumeSlider(recording: recording, recorder: recorder)
                }
                if recorder.recordings.count > 1 {
                    SpeakingPicker(recorder: recorder)
                }
                line
            }
            commands
        }
        .padding(16)
        .frame(width: 350)
        .foregroundStyle(Color(.Theme.textPrimary))
        .background(Color(.Theme.panel))
    }

    private var line: some View {
        Divider().overlay(Color(.Theme.separator))
    }

    private var commands: some View {
        VStack(alignment: .leading, spacing: 2) {
            RecordAppMenu(recorder: recorder, library: library)
                .menuStyle(.button).buttonStyle(MenuRowStyle()).menuIndicator(.hidden)
            Button("Open Window") {
                NSApp.activate()
                openWindow(id: MainWindow.id)
            }
            Button {
                NSApp.activate()
                openSettings()
            } label: {
                row("Settings…", "⌘,")
            }
            .keyboardShortcut(",")
            line.padding(.vertical, 6)
            Button {
                NSApp.terminate(nil)
            } label: {
                row("Quit", "⌘Q")
            }
            .keyboardShortcut("q")
        }
        .buttonStyle(MenuRowStyle())
    }

    private func row(_ title: LocalizedStringKey, _ keys: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(verbatim: keys).foregroundStyle(Color(.Theme.textSecondary)).accessibilityHidden(true)
        }
    }
}

/// A row that lights up under the pointer, like a menu item.
private struct MenuRowStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.horizontal, 8)
            .background(isHovered ? Color(.Theme.selection) : .clear, in: .rect(cornerRadius: 7))
            .padding(.horizontal, -8)
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}

/// The apps that can be recorded by hand, and the project the meeting goes to.
struct RecordAppMenu: View {
    let recorder: RecordingCoordinator
    let library: LibraryModel
    /// Where the meeting goes. nil lets the owner choose.
    var project: UUID?

    var body: some View {
        AppsMenu(apps: recorder.idleApps, library: library, project: project) { app, project in
            Task { await recorder.startByHand(app, in: project) }
        }
        .equatable()
    }
}

/// An app that begins or stops to play changes the list twice a second. A menu drawn anew closes its submenu under the
/// pointer, so this one is compared by what it shows.
private struct AppsMenu: View, @MainActor Equatable {
    let apps: [AudioApp]
    let library: LibraryModel
    let project: UUID?
    let record: (AudioApp, UUID?) -> Void

    static func == (one: Self, other: Self) -> Bool {
        one.apps.map(\.id) == other.apps.map(\.id) && one.apps.map(\.source) == other.apps.map(\.source)
            && one.project == other.project
    }

    var body: some View {
        Menu {
            if apps.isEmpty {
                Text("No app has sound now")
            }
            ForEach(apps) { app in
                // With the inbox alone there is nothing to choose.
                if project != nil || library.projects.count < 2 {
                    Button(app.source.name) { record(app, project) }
                } else {
                    Menu(app.source.name) {
                        ForEach(library.projects) { project in
                            Button(project.displayName) { record(app, project.id) }
                        }
                    }
                }
            }
        } label: {
            Text("Record an App…")
        }
    }
}

/// A call in an app without a rule. It is being recorded already, so the question is whether to keep it.
struct KeepQuestion: View {
    let question: RecordingQuestion
    let recorder: RecordingCoordinator
    let library: LibraryModel
    /// Picked here. nil is the project the meeting is in.
    @State private var project: UUID?
    /// Typed here. Empty leaves the name as it is.
    @State private var title = ""
    @State private var always = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(
                    isOver
                        ? "The call in \(question.app.name) was recorded"
                        : "The call in \(question.app.name) is being recorded"
                )
                .fontWeight(.semibold)
                Text("Keep the recording?").foregroundStyle(Color(.Theme.textSecondary))
            }
            Grid(alignment: .leading, verticalSpacing: 8) {
                GridRow {
                    Text("Name").accessibilityHidden(true)
                    // Return saves the name at once, before the question is answered.
                    TextField("Name", text: $title, prompt: Text(verbatim: meeting?.title ?? question.app.name))
                        .labelsHidden().textFieldStyle(.roundedBorder)
                        .onSubmit(rename)
                }
                GridRow {
                    Text("Project").accessibilityHidden(true)
                    Picker("Project", selection: Binding(get: { chosen }, set: { project = $0 })) {
                        ForEach(library.projects) { Text($0.displayName).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                }
            }
            Toggle("Always do this for \(question.app.name)", isOn: $always).toggleStyle(.checkbox)
            HStack(spacing: 8) {
                Button("Keep") {
                    guard let chosen else {
                        return
                    }
                    Task { await recorder.answer(question, keepIn: chosen, title: title, remember: always) }
                }
                .buttonStyle(.main)
                Button("Do Not Record") { Task { await recorder.decline(question) } }.buttonStyle(.regular)
            }
            unanswered
                .font(.callout).foregroundStyle(Color(.Theme.textSecondary))
        }
        // Moved elsewhere meanwhile: the latest choice counts.
        .onChange(of: current) { project = nil }
    }

    private var meeting: Meeting? {
        library.meetings.first { $0.id == question.meetingID }
    }

    /// Where the meeting is now: the owner may have moved it before answering.
    private var current: UUID? { meeting?.projectID ?? library.inboxID }

    private func rename() {
        guard let meeting, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        Task { await library.rename(meeting, to: title) }
    }

    private var chosen: UUID? { project ?? current }

    private var unanswered: Text {
        if let project = library.projects.first(where: { $0.id == current }), !project.isInbox {
            Text("Without an answer the recording stays in “\(project.displayName)”")
        } else {
            Text("Without an answer the recording stays in the inbox")
        }
    }

    private var isOver: Bool {
        !recorder.recordings.contains { $0.id == question.meetingID }
    }
}

private struct RecordingRow: View {
    let recording: ActiveRecording
    let recorder: RecordingCoordinator
    let library: LibraryModel

    var body: some View {
        let meeting = library.meetings.first { $0.id == recording.id }
        let title = meeting?.title ?? recording.app.source.name
        HStack(spacing: 10) {
            Circle().fill(Color(.Theme.alert)).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold).lineLimit(1)
                if let project = library.projects.first(where: { $0.id == meeting?.projectID }) {
                    Text("\(recording.app.source.name), project “\(project.displayName)”")
                        .font(.callout).foregroundStyle(Color(.Theme.textSecondary)).lineLimit(1)
                }
            }
            Spacer()
            RecordingClock(recording: recording, recorder: recorder) { Text(verbatim: $0) }
                .foregroundStyle(Color(.Theme.textSecondary))
            Button {
                Task { await recorder.stop(recording.id) }
            } label: {
                Image(systemName: "stop.fill").foregroundStyle(Color(.Theme.alert))
            }
            .buttonStyle(.regular)
            .accessibilityLabel(Text("Stop: \(title)"))
        }
    }
}

/// The running time of a recording. A view of its own, so that a tick draws only the time anew and not the menus and
/// lists around it.
struct RecordingClock: View {
    let recording: ActiveRecording
    let recorder: RecordingCoordinator
    let text: (String) -> Text

    var body: some View {
        text(MeetingClock.text(recorder.now.timeIntervalSince(recording.startedAt))).monospacedDigit()
    }
}

/// How loud the owner hears a call that is being recorded.
struct VolumeSlider: View {
    let recording: ActiveRecording
    let recorder: RecordingCoordinator
    /// To come back to after a mute.
    @State private var before: Float = 1

    var body: some View {
        let volume = recorder.volume(of: recording.id)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button {
                    if volume > 0 {
                        before = volume
                    }
                    set(volume > 0 ? 0 : before)
                } label: {
                    Image(systemName: volume > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .frame(width: 22, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    volume > 0 ? Text("Mute \(recording.app.source.name)") : Text("Unmute \(recording.app.source.name)")
                )
                Slider(value: Binding(get: { volume }, set: set), in: 0...1) {
                    Text("Volume of \(recording.app.source.name)")
                }
                .labelsHidden().controlSize(.small)
                Text(verbatim: volume.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            .foregroundStyle(Color(.Theme.textSecondary))
            .help(Text("Only what you hear. The recording keeps its full volume."))
            if recorder.volumeFailures.contains(recording.id) {
                Label("The volume of this call cannot be changed", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Color(.Theme.alert))
            }
        }
    }

    private func set(_ volume: Float) {
        Task { await recorder.setVolume(volume, of: recording.id) }
    }
}

/// In which of several calls the owner speaks.
struct SpeakingPicker: View {
    let recorder: RecordingCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Your voice goes to", systemImage: "mic").foregroundStyle(Color(.Theme.textSecondary))
            HStack(spacing: 2) {
                ForEach(recorder.recordings) { recording in
                    let isSelected = recorder.speakingIn == recording.id
                    Button(recording.app.source.name) { Task { await recorder.speak(in: recording.id) } }
                        .buttonStyle(.plain)
                        .fontWeight(.semibold).lineLimit(1)
                        .foregroundStyle(isSelected ? Color(.Theme.onMe) : Color(.Theme.textPrimary))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(isSelected ? Color(.Theme.me) : .clear, in: .rect(cornerRadius: 7))
                        .contentShape(.rect)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color(.Theme.controlFill), in: .rect(cornerRadius: 9))
        }
    }
}
