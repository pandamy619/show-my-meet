import Foundation

/// A folder like the one of Ollama. The files have the right size but hold no model and take no space.
enum FakeOllama {
    static func add(_ name: String, megabytes: Int = 1, kind: String = "qwen3", to folder: URL) throws {
        let parts = name.split(separator: ":").map(String.init)
        let owner = parts[0].contains("/") ? parts[0] : "library/\(parts[0])"
        let manifests = folder.appending(path: "models/manifests/registry.ollama.ai/\(owner)")
        let blobs = folder.appending(path: "models/blobs")
        for new in [manifests, blobs] {
            try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        }
        let digest = "sha256:\(name.utf8.map { String($0, radix: 16) }.joined())"
        let manifest = """
            {"layers": [{"mediaType": "application/vnd.ollama.image.license", "digest": "sha256:0", "size": 1}, \
            {"mediaType": "application/vnd.ollama.image.model", "digest": "\(digest)", "size": 1}]}
            """
        try Data(manifest.utf8).write(to: manifests.appending(path: parts[1]))
        try write(kind, megabytes, to: blobs.appending(path: digest.replacingOccurrences(of: ":", with: "-")))
    }

    static func write(_ kind: String, _ megabytes: Int, to file: URL) throws {
        var data = Data("GGUF".utf8)
        func add(_ number: some FixedWidthInteger) {
            withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) }
        }
        add(UInt32(3))
        add(UInt64(0))
        add(UInt64(1))
        add(UInt64(20))
        data.append(Data("general.architecture".utf8))
        add(UInt32(8))
        add(UInt64(kind.utf8.count))
        data.append(Data(kind.utf8))
        try data.write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(megabytes) * 1_000_000)
        try handle.close()
    }
}
