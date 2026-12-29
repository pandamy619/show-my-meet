import Foundation

/// A language model on disk.
struct FoundModel: Sendable, Equatable, Identifiable {
    var id: String { name }
    /// `qwen3:14b` for a model of Ollama, else the name of the file without its ending.
    let name: String
    let file: URL
    let bytes: Int64
}

/// Finds language models in a place the owner chose: one GGUF file, a folder with such files, or the folder of Ollama,
/// which keeps them under names made of checksums.
enum ModelFolder {
    /// By name. Models that only search or see and do not write are left out.
    static func models(at place: URL) -> [FoundModel] {
        guard isFolder(place) else {
            return model(place, name: place.deletingPathExtension().lastPathComponent).map { [$0] } ?? []
        }
        // `~/.ollama`, `~/.ollama/models` or a folder of the same make elsewhere.
        for root in [place, place.appending(path: "models")] where isFolder(root.appending(path: "manifests")) {
            return ollama(root).sorted { $0.name < $1.name }
        }
        return files(in: place).sorted { $0.name < $1.name }
    }

    /// The model to begin with: the largest that leaves the Mac enough memory for the call and everything else.
    static func best(of models: [FoundModel], memory: UInt64) -> FoundModel? {
        let fitting = models.filter { Double($0.bytes) <= Double(memory) * 0.4 }
        return fitting.max { $0.bytes < $1.bytes } ?? models.min { $0.bytes < $1.bytes }
    }

    /// Whether the model would push everything else out of memory.
    static func isTooLarge(_ model: FoundModel, memory: UInt64) -> Bool {
        Double(model.bytes) > Double(memory) * 0.6
    }

    /// Manifests lie in `manifests/<registry>/<owner>/<model>/<tag>`.
    private static func ollama(_ root: URL) -> [FoundModel] {
        let manifests = root.appending(path: "manifests").resolvingSymlinksInPath()
        let depth = manifests.pathComponents.count
        return enumerate(manifests).compactMap { file in
            let parts = file.resolvingSymlinksInPath().pathComponents.dropFirst(depth)
            guard parts.count >= 3, let tag = parts.last, let data = FileManager.default.contents(atPath: file.path),
                let manifest = try? JSONDecoder().decode(OllamaManifest.self, from: data),
                let layer = manifest.layers.first(where: { $0.mediaType == "application/vnd.ollama.image.model" })
            else {
                return nil
            }
            let path = parts.dropFirst().dropLast()
            let name = path.first == "library" ? path.dropFirst() : path
            let blob = root.appending(path: "blobs/\(layer.digest.replacingOccurrences(of: ":", with: "-"))")
            return model(blob, name: "\(name.joined(separator: "/")):\(tag)")
        }
    }

    private static func files(in folder: URL) -> [FoundModel] {
        enumerate(folder).filter { $0.pathExtension.lowercased() == "gguf" }.compactMap {
            model($0, name: $0.deletingPathExtension().lastPathComponent)
        }
    }

    /// Files up to four folders deep, at most a thousand: the owner may have chosen the home folder.
    private static func enumerate(_ folder: URL) -> [URL] {
        guard
            let found = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        else {
            return []
        }
        var files: [URL] = []
        for case let file as URL in found {
            if found.level > 4 {
                found.skipDescendants()
            } else if (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                files.append(file)
            }
            if files.count >= 1000 {
                break
            }
        }
        return files
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    private static func model(_ file: URL, name: String) -> FoundModel? {
        guard let kind = GGUFFile.architecture(of: file), !kind.contains("bert"), !kind.contains("embed"),
            !["clip", "t5encoder", "whisper"].contains(kind),
            let bytes = (try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        else {
            return nil
        }
        return FoundModel(name: name, file: file, bytes: Int64(bytes))
    }
}

private struct OllamaManifest: Decodable {
    struct Layer: Decodable {
        let mediaType: String
        let digest: String
    }
    let layers: [Layer]
}

/// The beginning of a GGUF file, read without the engine.
enum GGUFFile {
    /// What kind of model it is, `qwen3` for example. nil when the file is something else.
    static func architecture(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096), data.prefix(4) == Data("GGUF".utf8) else {
            return nil
        }
        // Among the first entries: the key, the type of the value (8 is text), its length, the text.
        let key = Data("general.architecture".utf8)
        guard let found = data.range(of: key), data.count >= found.upperBound + 12 else {
            return nil
        }
        let length = data[(found.upperBound + 4)..<(found.upperBound + 12)].reversed().reduce(0) {
            $0 << 8 | UInt64($1)
        }
        let start = found.upperBound + 12
        guard length > 0, length < 64, start + Int(length) <= data.count else {
            return nil
        }
        return String(bytes: data[start..<(start + Int(length))], encoding: .utf8)
    }
}
