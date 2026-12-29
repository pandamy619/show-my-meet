import SwiftUI

/// The owner gives a voice another name than the one it is known by. One of the two is wrong, or it is someone else.
struct FamiliarVoice {
    enum Answer {
        /// The known name is right.
        case known
        /// The new name is right, in all meetings.
        case renamed
        case someoneElse
    }

    let voice: KnownVoice
    let name: String
}

extension View {
    func asksAboutFamiliarVoice(
        _ question: Binding<FamiliarVoice?>, _ answer: @escaping (FamiliarVoice, FamiliarVoice.Answer) -> Void
    ) -> some View {
        confirmationDialog(
            question.wrappedValue.map { Text("The app knows this voice as “\($0.voice.name)”") } ?? Text(verbatim: ""),
            isPresented: Binding(
                get: { question.wrappedValue != nil }, set: { if !$0 { question.wrappedValue = nil } }),
            presenting: question.wrappedValue
        ) { asked in
            Button("It Is \(asked.voice.name)") { answer(asked, .known) }
            Button("Rename \(asked.voice.name) to \(asked.name) Everywhere") { answer(asked, .renamed) }
            Button("\(asked.name) Is Someone Else") { answer(asked, .someoneElse) }
        } message: { _ in
            Text("With two names for one voice the app does not know which to show, and shows none.")
        }
    }
}
