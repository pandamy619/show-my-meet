import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    let library: LibraryModel
    @Bindable var settings: AppSettings
    let showStatus: () -> Void
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var hasFailed = false
    @State private var size: Int64?
    @State private var wanted: Wanted?
    @State private var setsLimits = false

    /// A period that would delete something at once.
    private struct Wanted {
        let days: Int
        let meetings: Int
    }

    var body: some View {
        SettingsSection(title: "Startup") {
            RowGroup {
                SettingsRow(
                    title: "Open at login",
                    detail: hasFailed
                        ? Text("macOS did not allow it. Check Login Items in System Settings.")
                        : Text("Calls are not noticed while the app is closed")
                ) {
                    Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setLogin))
                        .toggleStyle(.switch).labelsHidden()
                }
            }
        }
        SettingsSection(
            title: "Screen sharing",
            note:
                "macOS does not guarantee it. Check before an important call, or share one window, not the screen."
        ) {
            RowGroup {
                SettingsRow(
                    title: "Hide the app from screen sharing and screenshots",
                    detail: settings.hidesWindows
                        ? Text("The icon in the menu bar stays visible")
                        : Text("Windows that were hidden are shown again after the app restarts")
                ) {
                    Toggle("Hide the app from screen sharing and screenshots", isOn: $settings.hidesWindows)
                        .toggleStyle(.switch).labelsHidden()
                }
            }
        }
        SettingsSection(
            title: "Recordings",
            note: """
                Text, speakers, summaries and tasks stay. Without the sound you cannot listen to a meeting, and a \
                better speech model cannot transcribe it again.
                """
        ) {
            RowGroup {
                SettingsRow(title: "Keep the sound of meetings") {
                    Picker("Keep the sound of meetings", selection: Binding(get: { settings.audioDays }, set: ask)) {
                        Text("Until I delete it").tag(Int?.none)
                        ForEach(AppSettings.audioPeriods, id: \.self) { days in
                            Text("\(days) days").tag(Optional(days))
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(title: "Storage limit of projects", detail: limits) {
                    Button("Set a Limit…") { setsLimits = true }.buttonStyle(.regular)
                }
                SettingsRow(
                    title: "Sound of all meetings",
                    detail: size.map { Text("Now \($0.asSize)") }
                ) {
                    Button("Details", action: showStatus).buttonStyle(.plain).foregroundStyle(Color(.Theme.others))
                }
            }
        }
        .confirmationDialog(
            wanted.map { Text("Delete the sound of \($0.meetings) meetings now?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { wanted != nil }, set: { if !$0 { wanted = nil } }), presenting: wanted
        ) { wanted in
            Button("Delete Sound", role: .destructive) {
                settings.audioDays = wanted.days
            }
        } message: { wanted in
            Text("They are older than \(wanted.days) days. This cannot be undone. From now on it happens by itself.")
        }
        .sheet(isPresented: $setsLimits) { AudioLimitSheet(library: library) }
        .task(id: Kept(days: settings.audioDays, limits: library.projects.map(\.audioLimit))) {
            size = await library.audioSizes().values.reduce(0, +)
        }
    }

    /// What decides how much sound there is.
    private struct Kept: Equatable {
        let days: Int?
        let limits: [Int64?]
    }

    private var limits: Text {
        let limits = library.projects.compactMap { project in
            project.audioLimit.map { "\(project.displayName): \($0.asSize)" }
        }
        return limits.isEmpty ? Text("No limit") : Text(verbatim: limits.formatted(.list(type: .and, width: .narrow)))
    }

    private func ask(_ days: Int?) {
        Task {
            let meetings = await library.expiredAudio(days)
            if let days, meetings > 0 {
                wanted = Wanted(days: days, meetings: meetings)
            } else {
                settings.audioDays = days
            }
        }
    }

    private func setLogin(_ isOn: Bool) {
        do {
            if isOn {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            hasFailed = false
        } catch {
            AppLogger.app.error("Cannot change the login item: \(String(describing: error), privacy: .public)")
            hasFailed = true
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
