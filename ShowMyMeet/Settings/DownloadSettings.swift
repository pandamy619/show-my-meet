import SwiftUI

/// The models the app can download by itself: how far they are, and what can be done about it.
struct DownloadSettings: View {
    let download: ModelDownload
    @State private var toDelete: CatalogueModel?

    var body: some View {
        SettingsSection(
            title: "Download a model",
            note: """
                From huggingface.co, where the makers of the model publish it. A separate process inside the app does \
                it, the only one with a network; it knows nothing of your meetings.
                """
        ) {
            RowGroup {
                ForEach(CatalogueModel.all) { model in
                    row(model, download.states[model.id] ?? .absent)
                }
            }
        }
        .confirmationDialog(
            toDelete.map { Text("Delete \($0.title)?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), presenting: toDelete
        ) { model in
            Button("Delete", role: .destructive) { Task { await download.delete(model) } }
        } message: { _ in
            Text("Summaries and tasks stay. The model can be downloaded again.")
        }
    }

    private func row(_ model: CatalogueModel, _ state: ModelDownload.State) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "\(model.title), \(size(model.bytes))")
                    Text(model.advice).font(.callout).foregroundStyle(Color(.Theme.textSecondary))
                }
                Spacer(minLength: 16)
                actions(model, state)
            }
            if case .running(let bytes) = state {
                ProgressView(value: Double(bytes), total: Double(model.bytes))
                    .accessibilityLabel(Text("Downloaded"))
            }
            detail(model, state).font(.callout).monospacedDigit()
        }
    }

    @ViewBuilder private func actions(_ model: CatalogueModel, _ state: ModelDownload.State) -> some View {
        switch state {
        case .absent:
            Button("Download") { download.start(model) }.buttonStyle(.regular)
        case .partial:
            Button("Go On") { download.start(model) }.buttonStyle(.regular)
            deleteButton(model)
        case .running:
            Button("Stop") { download.stop(model) }.buttonStyle(.regular)
        case .checking:
            ProgressView().controlSize(.small)
        case .ready:
            if download.isChosen(model) {
                Label("in use", systemImage: "checkmark").foregroundStyle(Color(.Theme.success))
            } else {
                Button("Use") { download.choose(model) }.buttonStyle(.regular)
            }
            deleteButton(model)
        }
    }

    private func deleteButton(_ model: CatalogueModel) -> some View {
        Button("Delete…", systemImage: "trash") { toDelete = model }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color(.Theme.textSecondary))
    }

    @ViewBuilder private func detail(_ model: CatalogueModel, _ state: ModelDownload.State) -> some View {
        switch state {
        case .absent, .ready:
            EmptyView()
        case .checking:
            Text("Everything is here, comparing it with the checksum").foregroundStyle(Color(.Theme.textSecondary))
        case .running(let bytes):
            HStack(spacing: 14) {
                Text("\(size(bytes)) of \(size(model.bytes))")
                if let left = download.timeLeft(for: model) {
                    Text("about \(left) left")
                }
            }
            .foregroundStyle(Color(.Theme.textSecondary))
        case .partial(let bytes, let failure):
            HStack(spacing: 14) {
                if let failure {
                    Label {
                        Text(failure.explanation)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .foregroundStyle(Color(.Theme.alert))
                }
                if bytes > 0 {
                    Text("\(size(bytes)) of \(size(model.bytes)) are here")
                        .foregroundStyle(Color(.Theme.textSecondary))
                }
            }
        }
    }

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
    }
}

extension CatalogueModel {
    var title: String {
        switch id {
        case "qwen3-14b": "Qwen3 14B"
        case "qwen3-4b": "Qwen3 4B"
        default: id
        }
    }

    fileprivate var advice: LocalizedStringKey {
        id == "qwen3-14b"
            ? "Best in tests with real meetings. For Macs with 24 GB of memory and more"
            : "Quick and small, but misses tasks. For Macs with less memory"
    }
}

extension ModelDownload {
    /// nil while the speed is not known.
    func timeLeft(for model: CatalogueModel) -> String? {
        guard case .running(let bytes) = states[model.id], let speed = bytesPerSecond, speed > 1000 else {
            return nil
        }
        let minutes = max(1, (Double(model.bytes - bytes) / speed / 60).rounded(.up))
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }
}

extension DownloadFailure {
    var explanation: LocalizedStringKey {
        switch self {
        case .noConnection: "The connection broke off"
        case .refused: "The server does not give the file"
        case .noSpace: "There is not enough room on the disk"
        case .damaged: "The file came damaged and was deleted. Start again"
        case .stopped: "Stopped"
        case .failed: "The download broke off"
        }
    }
}
