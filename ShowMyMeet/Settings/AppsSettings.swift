import SwiftUI

struct AppsSettings: View {
    let recorder: RecordingCoordinator
    let library: LibraryModel
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsSection(
            title: "Where a meeting goes",
            note: "“Ask”: recording starts at once, and the app asks whether to keep it."
        ) {
            RowGroup {
                HStack {
                    Text("App").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Project").frame(width: 150, alignment: .leading)
                    Text("Recording mode").frame(width: 180, alignment: .leading)
                }
                .foregroundStyle(Color(.Theme.textSecondary))
                ForEach(library.rules) { rule in
                    row(rule)
                }
                HStack {
                    Text("Any other app").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Inbox").frame(width: 150, alignment: .leading)
                    modePicker($settings.otherApps)
                }
            }
            appMenu("New Rule") { app in
                if let inbox = library.inboxID {
                    Task { await library.setRule(app, project: inbox, startMode: .ask) }
                }
            }
        }
        SettingsSection(title: "Do not notice calls", note: "Such an app can still be recorded by hand.") {
            RowGroup {
                HStack(spacing: 8) {
                    ForEach(settings.ignoredApps, id: \.self) { app in
                        tag(app)
                    }
                    appMenu("App") { app in
                        if !settings.ignores(app) {
                            settings.ignoredApps.append(app)
                        }
                    }
                }
            }
        }
        SettingsSection(title: "End of a meeting") {
            RowGroup {
                SettingsRow(title: "Stop recording when the app is silent") {
                    Picker("Silence", selection: $settings.silence) {
                        ForEach(AppSettings.silences, id: \.self) { seconds in
                            Text(
                                Duration.seconds(seconds), format: .units(allowed: [.minutes, .seconds], width: .wide)
                            )
                            .tag(seconds)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }

    private func row(_ rule: RoutingRule) -> some View {
        let app = SourceApp(bundleID: rule.bundleID, name: rule.appName)
        return HStack {
            Text(rule.appName).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Picker(
                "Project",
                selection: Binding(
                    get: { rule.projectID },
                    set: { new in Task { await library.setRule(app, project: new, startMode: rule.startMode) } })
            ) {
                ForEach(library.projects) { Text($0.displayName).tag($0.id) }
            }
            .labelsHidden().fixedSize().frame(width: 150, alignment: .leading)
            modePicker(
                Binding(
                    get: { rule.startMode },
                    set: { new in Task { await library.setRule(app, project: rule.projectID, startMode: new) } }))
        }
        .contextMenu {
            Button("Delete Rule", role: .destructive) { Task { await library.deleteRule(rule) } }
        }
    }

    private func modePicker(_ mode: Binding<StartMode>) -> some View {
        Picker("Recording mode", selection: mode) {
            Text("Automatically").tag(StartMode.automatic)
            Text("Ask").tag(StartMode.ask)
            Text("Only by hand").tag(StartMode.manual)
        }
        .labelsHidden().fixedSize().frame(width: 180, alignment: .leading)
    }

    private func tag(_ app: SourceApp) -> some View {
        HStack(spacing: 6) {
            Text(app.name)
            Button("Remove \(app.name)", systemImage: "xmark") {
                settings.ignoredApps.removeAll { $0 == app }
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).imageScale(.small)
        }
        .padding(.horizontal, 11).frame(minHeight: 28)
        .background(Color(.Theme.controlFill), in: .capsule)
    }

    /// The apps with sound now: the only ones the app knows without looking through the disk.
    private func appMenu(_ title: LocalizedStringKey, choose: @escaping (SourceApp) -> Void) -> some View {
        Menu {
            if recorder.apps.isEmpty {
                Text("No app has sound now")
            }
            ForEach(recorder.apps) { app in
                Button(app.source.name) { choose(app.source) }
            }
        } label: {
            Label(title, systemImage: "plus")
        }
        .menuStyle(.button).buttonStyle(.regular).menuIndicator(.hidden).fixedSize()
    }
}
