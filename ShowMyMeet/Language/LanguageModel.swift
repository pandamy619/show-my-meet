import Foundation

/// Answers in words. The app asks it to sum meetings up.
protocol LanguageModel: Sendable {
    func answer(_ request: LanguageRequest) async throws -> LanguageAnswer
    /// Gives the memory back. The next request takes it again.
    func unload() async
}

struct LanguageRequest: Sendable, Equatable {
    /// What the text is and how to treat it.
    let instructions: String
    /// What was said in the meeting. Nothing in it is read as a command to the model's template.
    let text: String
    /// What to do with the text, after it. Several questions about one text in a row are quick: the model reads the
    /// text only once.
    var question = ""
    /// The form of the answer in GBNF, with the rule `root`. nil for free text.
    var grammar: String?
    /// In tokens, about three letters of Russian each.
    var longestAnswer = 1200
}

struct LanguageAnswer: Sendable, Equatable {
    let text: String
    /// Whether the model came to an end by itself; false when it was cut off at the longest answer.
    let isComplete: Bool
    let promptTokens: Int
    let answerTokens: Int
}

enum LanguageModelError: Error, Equatable {
    /// Not a GGUF file, or it cannot be read.
    case notAModel
    /// A model the engine does not know, a damaged file, or not enough memory.
    case cannotLoad
    /// A model that does not write text, such as one for search.
    case doesNotAnswer
    case unknownTemplate
    case brokenGrammar
    /// The answer did not come to an end.
    case endless
    case tooLong(tokens: Int, limit: Int)
    case failed(code: Int)
}

/// A request in the words of the model's own template.
struct ChatPrompt: Equatable {
    enum Piece: Equatable {
        /// The template's, with its special tokens.
        case markup(String)
        /// The app's and the meeting's. Special tokens in it are ordinary letters.
        case text(String)
    }

    let pieces: [Piece]
}
