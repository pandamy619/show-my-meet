import Foundation

/// A language model the app can download. The list is fixed: the network process is told a name from it, never an
/// address.
struct CatalogueModel: Sendable, Identifiable, Equatable {
    let id: String
    /// On huggingface.co, by the makers of the model.
    let repository: String
    /// The files of a revision never change.
    let revision: String
    let file: String
    let bytes: Int64
    let sha256: String

    /// nil only when an entry of the list is misspelled, which a test would notice.
    var url: URL? {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(file)")
    }

    /// Apache License 2.0, the best first.
    static let all = [
        CatalogueModel(
            id: "qwen3-14b", repository: "Qwen/Qwen3-14B-GGUF", revision: "530227a7d994db8eca5ab5ced2fb692b614357fd",
            file: "Qwen3-14B-Q4_K_M.gguf", bytes: 9_001_752_960,
            sha256: "500a8806e85ee9c83f3ae08420295592451379b4f8cf2d0f41c15dffeb6b81f0"),
        CatalogueModel(
            id: "qwen3-4b", repository: "Qwen/Qwen3-4B-GGUF", revision: "bc640142c66e1fdd12af0bd68f40445458f3869b",
            file: "Qwen3-4B-Q4_K_M.gguf", bytes: 2_497_280_256,
            sha256: "7485fe6f11af29433bc51cab58009521f205840f5b4ae3a32fa7f92e8534fdf5"),
    ]

    /// Whether the download may go on at an address the server names: only encrypted, and only at Hugging Face, whose
    /// files lie on servers of `hf.co`.
    static func isAllowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user() == nil, url.port == nil, let host = url.host()?.lowercased()
        else {
            return false
        }
        return ["huggingface.co", "hf.co"].contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}
