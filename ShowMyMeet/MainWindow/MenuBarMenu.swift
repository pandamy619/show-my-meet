import SwiftUI

/// Plain controls until the design is ready: they only call the recorder and the library.
struct MenuBarIcon: View {
    let recorder: RecordingCoordinator?

    var body: some View {
        let count = recorder?.recordings.count ?? 0
        Image(systemName: symbol(count))
            .accessibilityLabel(count == 0 ? Text("Not recording") : Text("Recording"))
    }

    private func symbol(_ count: Int) -> String {
        if recorder?.questions.isEmpty == false {
            return "questionmark.circle.fill"
        }
        return count == 0 ? "person.wave.2" : "record.circle.fill"
    }
}

struct MenuBarMenu: View {
    let recorder: RecordingCoordinator
    let library: LibraryModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ForEach(recorder.questions) { question in
            Menu("Record the call in \(question.app.name)?") {
                QuestionButtons(question: question, recorder: recorder, library: library)
            }
        }
        ForEach(recorder.recordings) { recording in
            Button("Stop recording \(recording.app.source.name)") {
                Task { await recorder.stop(recording.id) }
            }
        }
        Menu("Record an app") {
            ForEach(recorder.idleApps) { app in
                Button(app.source.name) {
                    Task { await recorder.startByHand(app) }
                }
            }
        }
        Divider()
        Button("Show Meetings") {
            NSApp.activate()
            openWindow(id: MainWindow.id)
        }
        Button("Quit Show My Meet") { NSApp.terminate(nil) }
    }
}

struct QuestionButtons: View {
    let question: RecordingQuestion
    let recorder: RecordingCoordinator
    let library: LibraryModel

    var body: some View {
        ForEach(library.projects) { project in
            Button("Always record to \(Text(project.displayName))") {
                Task { await recorder.answer(question, keepIn: project.id, remember: true) }
            }
        }
        Button("Record this time only") {
            Task { await recorder.answer(question, keepIn: nil, remember: false) }
        }
        Button("Do not record", role: .destructive) {
            Task { await recorder.decline(question) }
        }
    }
}

extension RecordingCoordinator {
    var idleApps: [AudioApp] {
        apps.filter { app in !recordings.contains { $0.app.id == app.id } }
    }
}

extension Project {
    var displayName: String {
        isInbox ? String(localized: "Inbox") : name
    }
}
