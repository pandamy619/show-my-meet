import SwiftUI
import UniformTypeIdentifiers

/// Which language model sums meetings up: a file or a folder the owner points to, changed at any time.
struct ModelSettings: View {
    let models: ModelChoice
    let download: ModelDownload
    @State private var picks: Pick?

    private enum Pick {
        case ollama, file
    }

    var body: some View {
        SettingsSection(
            title: "Language model",
            note: "It makes the summaries and tasks of meetings on this Mac, without a network."
        ) {
            RowGroup {
                if let place = models.place {
                    chosen(place)
                } else {
                    Text("No model is chosen. Transcripts work without one, summaries do not.")
                        .foregroundStyle(Color(.Theme.textSecondary))
                }
                HStack(spacing: 8) {
                    Button("Ollama Folder…") { picks = .ollama }.buttonStyle(.regular)
                    Button("Model File…") { picks = .file }.buttonStyle(.regular)
                    Spacer()
                    if models.place != nil {
                        Button("Do Not Use a Model") { models.forget() }
                            .buttonStyle(.plain).foregroundStyle(Color(.Theme.textSecondary))
                    }
                }
            }
        }
        if models.foundNothing {
            Label(
                "There is no language model there. The previous choice stays.", systemImage: "exclamationmark.triangle"
            )
            .foregroundStyle(Color(.Theme.alert))
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(
                """
                Ollama keeps its models in the hidden folder “.ollama” of your home folder; the panel opens there. The \
                app reads the files itself, Ollama need not run.
                """)
            Text(
                """
                Any model in the GGUF format works as well. In tests with real meetings qwen3:14b (9 GB) did best; \
                smaller ones miss tasks.
                """)
        }
        .font(.callout).foregroundStyle(Color(.Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
        .task { models.refresh() }
        .fileImporter(
            isPresented: Binding(get: { picks != nil }, set: { if !$0 { picks = nil } }),
            allowedContentTypes: picks == .file ? [UTType(filenameExtension: "gguf") ?? .data, .data] : [.folder]
        ) { result in
            if case .success(let url) = result {
                models.choose(url)
                models.tryOut()
            }
        }
        .fileDialogBrowserOptions(.includeHiddenFiles)
        .fileDialogDefaultDirectory(picks == .file ? nil : Self.home.appending(path: ".ollama"))
        .fileDialogConfirmationLabel(Text("Use"))
        .fileDialogMessage(
            picks == .file
                ? Text("Choose a model file in the GGUF format")
                : Text("Choose the folder “.ollama” or one with GGUF files"))
        DownloadSettings(download: download)
    }

    /// The owner's home folder. In the sandbox the usual ways name the app's container.
    private static let home: URL = {
        guard let record = getpwuid(getuid()), let folder = record.pointee.pw_dir else {
            return URL(filePath: "/Users", directoryHint: .isDirectory)
        }
        return URL(filePath: String(cString: folder), directoryHint: .isDirectory)
    }()

    @ViewBuilder private func chosen(_ place: URL) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                if models.models.count > 1 {
                    Picker(
                        "Model",
                        selection: Binding(
                            get: { models.selected?.id },
                            set: { id in
                                models.select(models.models.first { $0.id == id })
                                models.tryOut()
                            })
                    ) {
                        if models.selected == nil {
                            Text("Choose a model").tag(String?.none)
                        }
                        ForEach(models.models) { model in
                            Text(verbatim: "\(model.name), \(size(model))").tag(Optional(model.id))
                        }
                    }
                    .labelsHidden().fixedSize()
                } else if let only = models.selected {
                    Text(verbatim: "\(only.name), \(size(only))")
                }
                Text(verbatim: (place.path as NSString).abbreviatingWithTildeInPath)
                    .font(.callout).foregroundStyle(Color(.Theme.textSecondary)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 16)
            status
        }
        if models.isTooLarge {
            Label(
                "Large for the memory of this Mac: other apps may become slow", systemImage: "exclamationmark.triangle"
            )
            .foregroundStyle(Color(.Theme.alert))
        }
    }

    private func size(_ model: FoundModel) -> String {
        model.bytes.formatted(.byteCount(style: .file))
    }

    @ViewBuilder private var status: some View {
        if models.isMissing {
            Label("not found", systemImage: "exclamationmark.triangle").foregroundStyle(Color(.Theme.alert))
        } else {
            switch models.check {
            case nil:
                Button("Try It") { models.tryOut() }.buttonStyle(.regular)
            case .running:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("trying it").foregroundStyle(Color(.Theme.textSecondary))
                }
            case .works:
                Label("works", systemImage: "checkmark").foregroundStyle(Color(.Theme.success))
            case .failed(let error):
                Label {
                    Text(error.explanation)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .foregroundStyle(Color(.Theme.alert))
            }
        }
    }
}

extension LanguageModelError {
    var explanation: LocalizedStringKey {
        switch self {
        case .notAModel: "This file is not a language model"
        case .cannotLoad: "The model does not open: it is damaged, of an unknown kind or too large"
        case .doesNotAnswer, .unknownTemplate: "This model is not made for conversations"
        case .tooLong: "The meeting is too long for this model"
        case .brokenGrammar, .endless, .failed: "The model did not give a usable answer"
        }
    }
}
