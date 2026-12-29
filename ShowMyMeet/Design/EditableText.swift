import SwiftUI

/// A name that is changed where it stands: a click turns it into a field. Return or a click into another field saves,
/// Esc leaves the name as it was.
struct EditableText: View {
    let text: String
    let help: LocalizedStringKey
    let rename: (String) -> Void
    @State private var draft = ""
    @State private var isEditing = false
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if isEditing {
                // As wide as what is typed, so the text after it stays close.
                Text(verbatim: draft).lineLimit(1).hidden().accessibilityHidden(true)
                    .padding(.trailing, 6).frame(minWidth: 40, alignment: .leading)
                    .overlay(alignment: .leading) { field }
            } else {
                Button {
                    draft = text
                    isEditing = true
                } label: {
                    Text(text).lineLimit(1).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .help(Text(help))
                .accessibilityHint(Text(help))
            }
        }
        // Drawn around the name, so nothing moves when it becomes a field.
        .background {
            RoundedRectangle(cornerRadius: 6).fill(Color(.Theme.controlFill))
                .padding(.horizontal, -6).padding(.vertical, -2)
                .opacity(isEditing ? 1 : isHovered ? 0.6 : 0)
        }
    }

    private var field: some View {
        TextField(help, text: $draft).labelsHidden().textFieldStyle(.plain)
            .focused($isFocused)
            .onSubmit(save)
            .onExitCommand { isEditing = false }
            .onChange(of: isFocused) { if !isFocused { save() } }
            .onAppear { isFocused = true }
            .onDisappear(perform: save)
    }

    private func save() {
        guard isEditing else {
            return
        }
        (isEditing, isHovered) = (false, false)
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != text {
            rename(name)
        }
    }
}
