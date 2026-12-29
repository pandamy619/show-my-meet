import Foundation

/// A GGUF file with a language model of a few kilobytes. Its weights are arbitrary, so it writes nonsense, but the
/// engine reads and runs it as it does a real one.
enum TinyLanguageModel {
    private static let width = 32
    private static let hidden = 64

    /// - Parameter template: nil makes a model that is not for conversations.
    static func file(template: String? = "{{ '<|im_start|>' }}") -> Data {
        let tokens = ["<unk>", "<s>", "</s>"] + (0..<256).map { String(format: "<0x%02X>", $0) }
        let kinds: [Int32] = [2, 3, 3] + [Int32](repeating: 6, count: 256)
        var entries: [(String, Value)] = [
            ("general.architecture", .text("llama")),
            ("llama.context_length", .number(2048)),
            ("llama.embedding_length", .number(UInt32(width))),
            ("llama.block_count", .number(1)),
            ("llama.feed_forward_length", .number(UInt32(hidden))),
            ("llama.attention.head_count", .number(2)),
            ("llama.attention.layer_norm_rms_epsilon", .real(1e-5)),
            ("tokenizer.ggml.model", .text("llama")),
            ("tokenizer.ggml.tokens", .texts(tokens)),
            ("tokenizer.ggml.scores", .reals([Float](repeating: 0, count: tokens.count))),
            ("tokenizer.ggml.token_type", .integers(kinds)),
            ("tokenizer.ggml.bos_token_id", .number(1)),
            ("tokenizer.ggml.eos_token_id", .number(2)),
        ]
        if let template {
            entries.append(("tokenizer.chat_template", .text(template)))
        }
        let square = [width, width]
        let tensors: [(String, [Int])] = [
            ("token_embd.weight", [width, tokens.count]), ("output_norm.weight", [width]),
            ("output.weight", [width, tokens.count]), ("blk.0.attn_norm.weight", [width]),
            ("blk.0.attn_q.weight", square), ("blk.0.attn_k.weight", square), ("blk.0.attn_v.weight", square),
            ("blk.0.attn_output.weight", square), ("blk.0.ffn_norm.weight", [width]),
            ("blk.0.ffn_gate.weight", [width, hidden]), ("blk.0.ffn_down.weight", [hidden, width]),
            ("blk.0.ffn_up.weight", [width, hidden]),
        ]
        return write(entries, tensors)
    }

    private enum Value {
        case text(String), number(UInt32), real(Float), texts([String]), reals([Float]), integers([Int32])
    }

    private static func write(_ entries: [(String, Value)], _ tensors: [(String, [Int])]) -> Data {
        var data = Data("GGUF".utf8)
        data.add(UInt32(3))
        data.add(UInt64(tensors.count))
        data.add(UInt64(entries.count))
        for (key, value) in entries {
            data.add(key)
            switch value {
            case .text(let text):
                data.add(UInt32(8))
                data.add(text)
            case .number(let number):
                data.add(UInt32(4))
                data.add(number)
            case .real(let real):
                data.add(UInt32(6))
                data.add(real.bitPattern)
            case .texts(let texts):
                data.addArray(of: 8, count: texts.count)
                texts.forEach { data.add($0) }
            case .reals(let reals):
                data.addArray(of: 6, count: reals.count)
                reals.forEach { data.add($0.bitPattern) }
            case .integers(let integers):
                data.addArray(of: 5, count: integers.count)
                integers.forEach { data.add($0) }
            }
        }
        // Weights are 32-bit numbers, and every tensor starts at a multiple of 32 bytes.
        var offset = 0
        for (name, shape) in tensors {
            data.add(name)
            data.add(UInt32(shape.count))
            shape.forEach { data.add(UInt64($0)) }
            data.add(UInt32(0))
            data.add(UInt64(offset))
            offset += (shape.reduce(4, *) + 31) / 32 * 32
        }
        data.append(Data(count: (32 - data.count % 32) % 32))
        for (index, tensor) in tensors.enumerated() {
            let count = tensor.1.reduce(1, *)
            for item in 0..<((count * 4 + 31) / 32 * 8) {
                data.add((sin(Float(item * 7 + index * 13)) / 4).bitPattern)
            }
        }
        return data
    }
}

extension Data {
    fileprivate mutating func add(_ value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    fileprivate mutating func add(_ text: String) {
        add(UInt64(text.utf8.count))
        append(contentsOf: text.utf8)
    }

    fileprivate mutating func addArray(of kind: UInt32, count: Int) {
        add(UInt32(9))
        add(kind)
        add(UInt64(count))
    }
}
