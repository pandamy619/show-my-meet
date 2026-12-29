import SwiftUI

struct SettingsWindow: View {
    enum Tab: CaseIterable {
        case general, apps, model, status
    }

    let recorder: RecordingCoordinator
    let library: LibraryModel
    let settings: AppSettings
    let models: ModelChoice
    let download: ModelDownload
    @State var tab = Tab.general

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button {
                        tab = item
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .fontWeight(tab == item ? .semibold : .regular)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).padding(.horizontal, 10)
                            .background(tab == item ? Color(.Theme.selection) : .clear, in: .rect(cornerRadius: 7))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
                Spacer()
            }
            .padding(12).frame(width: 214).background(Color(.Theme.sidebar))
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(tab.title).font(.title2.bold())
                    switch tab {
                    case .general: GeneralSettings(library: library, settings: settings) { tab = .status }
                    case .apps: AppsSettings(recorder: recorder, library: library, settings: settings)
                    case .model: ModelSettings(models: models, download: download)
                    case .status: StatusSettings(library: library)
                    }
                }
                .padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(.Theme.background))
        }
        .frame(width: 860, height: 560)
        .foregroundStyle(Color(.Theme.textPrimary))
    }
}

extension SettingsWindow.Tab {
    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .apps: "Apps"
        case .model: "Model"
        case .status: "Status"
        }
    }

    var symbol: String {
        switch self {
        case .general: "person"
        case .apps: "square.grid.2x2"
        case .model: "cpu"
        case .status: "waveform.path.ecg"
        }
    }
}

struct SettingsSection<Content: View>: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).fontWeight(.semibold)
            content
            if let note {
                Text(note).font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
        }
    }
}

struct SettingsRow<Control: View>: View {
    let title: LocalizedStringKey
    var detail: Text?
    @ViewBuilder let control: Control

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                detail?.font(.callout).foregroundStyle(Color(.Theme.textSecondary))
            }
            Spacer(minLength: 16)
            control
        }
    }
}
