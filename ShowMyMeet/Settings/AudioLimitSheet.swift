import SwiftUI

/// Sets how much the sound of a project may take, for one project or for several at once.
struct AudioLimitSheet: View {
    static let gigabyte: Int64 = 1_000_000_000

    /// A limit that would delete something at once.
    private struct Wanted {
        let limit: Int64
        let meetings: Int
    }

    let library: LibraryModel
    @State private var chosen: Set<UUID>
    @State private var typed: String
    @State private var sizes: [UUID: Int64] = [:]
    @State private var wanted: Wanted?
    @Environment(\.dismiss) private var dismiss

    init(library: LibraryModel, chosen: Set<UUID> = []) {
        self.library = library
        _chosen = State(initialValue: chosen)
        _typed = State(initialValue: Self.shared(chosen, library.projects))
    }

    /// The limit the chosen projects have now, as it is typed. Empty when they differ.
    static func shared(_ chosen: Set<UUID>, _ projects: [Project]) -> String {
        let limits = Set(projects.filter { chosen.contains($0.id) }.map(\.audioLimit))
        return limits.count == 1 ? limits.compactMap(\.self).first.map { String($0 / gigabyte) } ?? "" : ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Storage limit").font(.title2.bold())
            Text(
                """
                When the sound of a project takes more than its limit, the oldest is deleted, down to the limit. Text, \
                speakers, summaries and tasks stay.
                """
            )
            .foregroundStyle(Color(.Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                RowGroup {
                    ForEach(library.projects) { project in
                        row(project)
                    }
                }
            }
            .frame(maxHeight: 260).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Limit for each chosen project")
                Spacer()
                TextField("No limit", text: $typed).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    .labelsHidden().frame(width: 110).accessibilityLabel(Text("Limit for each chosen project"))
                Text("GB")
            }
            Text(isValid ? "An empty field means no limit" : "Enter a whole number of gigabytes, 1 or more")
                .font(.callout).foregroundStyle(isValid ? Color(.Theme.textSecondary) : Color(.Theme.alert))
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.regular).keyboardShortcut(.cancelAction)
                Button("Save", action: ask).buttonStyle(.main).keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty || !isValid)
            }
        }
        .padding(24).frame(width: 460)
        .foregroundStyle(Color(.Theme.textPrimary)).background(Color(.Theme.panel))
        .task { sizes = await library.audioSizes() }
        .onChange(of: chosen) { old, new in
            // What the owner typed stays.
            if typed == Self.shared(old, library.projects) {
                typed = Self.shared(new, library.projects)
            }
        }
        .confirmationDialog(
            wanted.map { Text("Delete the sound of \($0.meetings) meetings now?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { wanted != nil }, set: { if !$0 { wanted = nil } }), presenting: wanted
        ) { wanted in
            Button("Delete Sound", role: .destructive) { save(wanted.limit) }
        } message: { wanted in
            Text(
                """
                The limit of \(wanted.limit.asSize) is exceeded. This cannot be undone. From now on it happens by \
                itself.
                """)
        }
    }

    private func row(_ project: Project) -> some View {
        Toggle(
            isOn: Binding(
                get: { chosen.contains(project.id) },
                set: { if $0 { chosen.insert(project.id) } else { chosen.remove(project.id) } })
        ) {
            HStack {
                ProjectMark(project: project)
                Text(project.displayName).lineLimit(1)
                Spacer()
                AudioSize(project: project, size: sizes[project.id, default: 0]).monospacedDigit()
                    .foregroundStyle(Color(.Theme.textSecondary))
            }
        }
        .toggleStyle(.checkbox)
    }

    private var isValid: Bool { Self.limit(typed) != nil }

    /// - Returns: bytes, `.some(nil)` for no limit, nil when it is not a number of gigabytes.
    static func limit(_ typed: String) -> Int64?? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty {
            return .some(nil)
        }
        guard let count = Int64(typed), (1...100_000).contains(count) else {
            return nil
        }
        return count * gigabyte
    }

    private func ask() {
        guard let limit = Self.limit(typed) else {
            return
        }
        Task {
            if let limit {
                let meetings = await library.excessAudio(Dictionary(uniqueKeysWithValues: chosen.map { ($0, limit) }))
                if meetings > 0 {
                    wanted = Wanted(limit: limit, meetings: meetings)
                    return
                }
            }
            save(limit)
        }
    }

    private func save(_ limit: Int64?) {
        Task {
            await library.setAudioLimit(limit, of: chosen)
            dismiss()
        }
    }
}

/// How much the sound of a project takes, and of how much if it has a limit.
struct AudioSize: View {
    let project: Project
    let size: Int64

    var body: some View {
        if let limit = project.audioLimit {
            Text("\(size.asSize) of \(limit.asSize)")
        } else {
            Text(verbatim: size.asSize)
        }
    }
}

extension Int64 {
    /// `1.2 GB`.
    var asSize: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}
