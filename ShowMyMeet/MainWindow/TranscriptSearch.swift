import SwiftUI

/// Looks for words in the transcript of a meeting: ⌘F, Return for the next line, Esc to stop.
struct TranscriptSearch: View {
    private struct Request: Equatable {
        let search: WordSearch?
        let lines: [TranscriptLine]
    }

    let lines: [TranscriptLine]
    @Binding var typed: String
    @Binding var found: FoundLines
    @FocusState private var isFocused: Bool

    var body: some View {
        let search = WordSearch(typed)
        HStack(spacing: 8) {
            Button("Search the transcript", systemImage: "magnifyingglass") { isFocused = true }
                .keyboardShortcut("f").foregroundStyle(Color(.Theme.textSecondary))
            TextField("Search the transcript", text: $typed).textFieldStyle(.plain).labelsHidden()
                .focused($isFocused)
                .onSubmit { found.step(by: 1) }
                .onExitCommand(perform: clear)
            if search != nil {
                results
            }
            if !typed.isEmpty {
                Button("Clear the search", systemImage: "xmark", action: clear)
                    .foregroundStyle(Color(.Theme.textSecondary))
            }
        }
        .labelStyle(.iconOnly).buttonStyle(.plain)
        .padding(.horizontal, 10).frame(maxWidth: 320, minHeight: 30)
        .background(Color(.Theme.controlFill), in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(.Theme.others), lineWidth: isFocused ? 2 : 0))
        .task(id: Request(search: search, lines: lines)) {
            let lines = lines
            let ids = await Task.detached {
                search.map { search in lines.filter { !search.ranges(in: $0.phrase.text).isEmpty }.map(\.id) } ?? []
            }.value
            if !Task.isCancelled {
                found.update(ids, for: search)
            }
        }
    }

    @ViewBuilder private var results: some View {
        Group {
            if found.lines.isEmpty {
                Text("Not found")
            } else {
                Text("\(found.place ?? 0) of \(found.lines.count)").monospacedDigit()
            }
        }
        .font(.callout).foregroundStyle(Color(.Theme.textSecondary)).lineLimit(1).fixedSize()
        Group {
            // A capital G: with a small one ⌘G alone goes back too.
            Button("Previous Line", systemImage: "chevron.up") { found.step(by: -1) }
                .keyboardShortcut("G", modifiers: [.command, .shift])
            Button("Next Line", systemImage: "chevron.down") { found.step(by: 1) }.keyboardShortcut("g")
        }
        .disabled(found.lines.isEmpty)
    }

    private func clear() {
        typed = ""
        isFocused = false
    }
}

extension WordSearch {
    /// The text with the words that were found standing out.
    func marked(_ text: String) -> AttributedString {
        var marked = AttributedString(text)
        for range in ranges(in: text) {
            if let range = Range(range, in: marked) {
                marked[range].backgroundColor = Color(.Theme.match)
                marked[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return marked
    }
}
