import Accelerate
import Foundation
import llama

/// Runs the language model of a GGUF file inside the app with llama.cpp (THIRD_PARTY_NOTICES.md), without a network and
/// without other processes. Works on a queue of its own, because one step can take a second.
actor LanguageEngine: LanguageModel {
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let queue = DispatchSerialQueue(label: "language", qos: .userInitiated)
    private let file: URL
    private let usesGPU: Bool
    private var model: LoadedModel?
    /// Still knows the last request, for the next one that begins alike.
    private var writer: LanguageWriter?

    /// - Parameter file: read when the first request comes. The app must be allowed to read it.
    init(file: URL, usesGPU: Bool = true) {
        self.file = file
        self.usesGPU = usesGPU
    }

    /// Reads the model, some gigabytes. Later requests find it ready.
    func load() throws {
        model = try model ?? LoadedModel(file: file, usesGPU: usesGPU)
    }

    /// Bytes that are no letter, such as half of one where an answer was cut off, become a question mark.
    static func text(_ bytes: [UInt8]) -> String {
        // The rule is about `Data`; the other initializer would lose the whole answer.
        // swiftlint:disable:next optional_data_string_conversion
        String(decoding: bytes, as: UTF8.self)
    }

    /// Gives the memory back.
    func unload() {
        writer = nil
        model = nil
    }

    /// Always the same answer to the same request. Can be cancelled between tokens.
    func answer(_ request: LanguageRequest) throws -> LanguageAnswer {
        try load()
        guard let model else {
            throw LanguageModelError.cannotLoad
        }
        let prompt = try model.tokens(of: try model.prompt(for: request))
        guard prompt.count + request.longestAnswer <= model.longestContext else {
            throw LanguageModelError.tooLong(tokens: prompt.count, limit: model.longestContext - request.longestAnswer)
        }
        let length = prompt.count + request.longestAnswer
        let writer: LanguageWriter
        if let last = self.writer, last.length >= length {
            writer = last
        } else {
            // The old one goes first, both may not fit into memory.
            self.writer = nil
            // With room for the next question about the same text.
            writer = try LanguageWriter(model: model, length: min(length + 1024, model.longestContext))
        }
        // Not kept after an error: nobody knows then what it has read.
        self.writer = nil
        try writer.begin(prompt, grammar: request.grammar)
        var bytes: [UInt8] = []
        var count = 0
        var isComplete = false
        while count < request.longestAnswer {
            try Task.checkCancellation()
            let token = try writer.next()
            if model.isEnd(token) {
                isComplete = true
                break
            }
            bytes += model.bytes(of: token)
            count += 1
            try writer.read([token])
        }
        self.writer = writer
        return LanguageAnswer(
            text: Self.text(bytes), isComplete: isComplete, promptTokens: prompt.count,
            answerTokens: count)
    }
}

/// The weights and the vocabulary. Freed with the object.
private final class LoadedModel {
    let model: OpaquePointer
    let usesGPU: Bool
    private let vocabulary: OpaquePointer

    private static let start: Void = {
        // The engine's own log goes to stderr otherwise.
        llama_log_set(
            { level, text, _ in
                if level == GGML_LOG_LEVEL_ERROR, let text {
                    AppLogger.language.error("\(String(cString: text), privacy: .private)")
                }
            }, nil)
        llama_backend_init()
    }()

    init(file: URL, usesGPU: Bool) throws {
        guard let handle = try? FileHandle(forReadingFrom: file),
            let magic = try? handle.read(upToCount: 4), magic == Data("GGUF".utf8)
        else {
            throw LanguageModelError.notAModel
        }
        try? handle.close()
        _ = Self.start
        var parameters = llama_model_default_params()
        parameters.load_mode = LLAMA_LOAD_MODE_MMAP
        // Ends at the first nil: no devices, only the processor.
        let none: [ggml_backend_dev_t?] = [nil]
        let model = none.withUnsafeBufferPointer { none in
            if !usesGPU {
                parameters.devices = UnsafeMutablePointer(mutating: none.baseAddress)
                parameters.n_gpu_layers = 0
            }
            return llama_model_load_from_file(file.path, parameters)
        }
        guard let model else {
            throw LanguageModelError.cannotLoad
        }
        guard let vocabulary = llama_model_get_vocab(model), llama_model_has_decoder(model),
            !llama_model_has_encoder(model), llama_model_chat_template(model, nil) != nil
        else {
            llama_model_free(model)
            throw LanguageModelError.doesNotAnswer
        }
        self.model = model
        self.vocabulary = vocabulary
        self.usesGPU = usesGPU
    }

    deinit {
        llama_model_free(model)
    }

    /// In tokens, the request and the answer together.
    var longestContext: Int { Int(llama_model_n_ctx_train(model)) }

    func prompt(for request: LanguageRequest) throws -> ChatPrompt {
        guard let template = llama_model_chat_template(model, nil) else {
            throw LanguageModelError.unknownTemplate
        }
        return try ChatPrompt(request, template: String(cString: template))
    }

    func tokens(of prompt: ChatPrompt) throws -> [llama_token] {
        try prompt.pieces.enumerated().flatMap { index, piece in
            switch piece {
            case .markup(let text): try tokens(of: text, isMarkup: true, isFirst: index == 0)
            case .text(let text): try tokens(of: text, isMarkup: false, isFirst: index == 0)
            }
        }
    }

    private func tokens(of text: String, isMarkup: Bool, isFirst: Bool) throws -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 8)
        var count = llama_tokenize(vocabulary, text, length, &tokens, Int32(tokens.count), isFirst, isMarkup)
        if count < 0, count != Int32.min {
            // How many there would have been.
            tokens = [llama_token](repeating: 0, count: Int(-count))
            count = llama_tokenize(vocabulary, text, length, &tokens, Int32(tokens.count), isFirst, isMarkup)
        }
        guard count >= 0 else {
            throw LanguageModelError.failed(code: Int(count))
        }
        return Array(tokens.prefix(Int(count)))
    }

    func bytes(of token: llama_token) -> [UInt8] {
        var piece = [CChar](repeating: 0, count: 64)
        var count = llama_token_to_piece(vocabulary, token, &piece, Int32(piece.count), 0, false)
        if count < 0 {
            piece = [CChar](repeating: 0, count: Int(-count))
            count = llama_token_to_piece(vocabulary, token, &piece, Int32(piece.count), 0, false)
        }
        return piece.prefix(max(0, Int(count))).map { UInt8(bitPattern: $0) }
    }

    func isEnd(_ token: llama_token) -> Bool {
        llama_vocab_is_eog(vocabulary, token)
    }

    var vocabularySize: Int { Int(llama_vocab_n_tokens(vocabulary)) }

    func grammar(_ text: String) throws -> UnsafeMutablePointer<llama_sampler> {
        guard let grammar = llama_sampler_init_grammar(vocabulary, text, "root") else {
            throw LanguageModelError.brokenGrammar
        }
        return grammar
    }
}

/// One answer being written: what the model has read so far and the form it has to keep.
private final class LanguageWriter {
    /// How many tokens the model reads at once.
    private static let step = 512

    private let model: LoadedModel
    private let context: OpaquePointer
    private let batch: OpaquePointer
    private var grammar: UnsafeMutablePointer<llama_sampler>?
    /// In tokens.
    let length: Int
    /// What the model has read, its own answer included.
    private var known: [llama_token] = []

    init(model: LoadedModel, length: Int) throws {
        var parameters = llama_context_default_params()
        parameters.n_ctx = UInt32(length)
        parameters.n_batch = UInt32(Self.step)
        parameters.n_ubatch = UInt32(Self.step)
        parameters.n_threads = 4
        parameters.n_threads_batch = 4
        parameters.offload_kqv = model.usesGPU
        parameters.op_offload = model.usesGPU
        guard let context = llama_init_from_model(model.model, parameters) else {
            throw LanguageModelError.cannotLoad
        }
        guard let batch = llama_batch_ext_init(context) else {
            llama_free(context)
            throw LanguageModelError.cannotLoad
        }
        self.model = model
        self.context = context
        self.batch = batch
        self.length = length
    }

    deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_sampler_free(grammar)
    }

    /// Starts a new answer. What the prompt has in common with the last one is not read again.
    func begin(_ prompt: [llama_token], grammar form: String?) throws {
        llama_sampler_free(grammar)
        grammar = nil
        grammar = try form.map(model.grammar)
        // The last token is always read: what comes next is known only right after reading.
        var common = min(zip(prompt, known).prefix { $0 == $1 }.count, prompt.count - 1)
        if !llama_memory_seq_rm(llama_get_memory(context), 0, llama_pos(common), -1) {
            // Some models cannot forget a part.
            llama_memory_clear(llama_get_memory(context), true)
            common = 0
        }
        known.removeSubrange(common...)
        try read(Array(prompt[common...]))
    }

    func read(_ tokens: [llama_token]) throws {
        for start in stride(from: 0, to: tokens.count, by: Self.step) {
            try Task.checkCancellation()
            llama_batch_ext_clear(batch)
            for token in tokens[start..<min(start + Self.step, tokens.count)] {
                var position = llama_pos(known.count)
                let index = llama_batch_ext_add_token(batch, 0, token)
                guard index >= 0, llama_batch_ext_set_pos(batch, index, &position),
                    llama_batch_ext_set_output_logits(batch, index, false)
                else {
                    throw LanguageModelError.failed(code: Int(index))
                }
                known.append(token)
            }
            if start + Self.step >= tokens.count {
                // Only what follows the last token matters.
                let last = Int32(tokens.count - start - 1)
                guard llama_batch_ext_set_output_logits(batch, last, true) else {
                    throw LanguageModelError.failed(code: Int(last))
                }
            }
            let code = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
            guard code == 0 else {
                throw LanguageModelError.failed(code: Int(code))
            }
        }
    }

    /// The likeliest token the form allows.
    func next() throws -> llama_token {
        guard let scores = llama_get_logits_ith(context, -1) else {
            throw LanguageModelError.failed(code: 0)
        }
        let all = UnsafeBufferPointer(start: scores, count: model.vocabularySize)
        let best = llama_token(vDSP.indexOfMaximum(all).0)
        guard let grammar else {
            return best
        }
        // Checking the whole vocabulary against the form is slow, and the best token nearly always fits.
        let token =
            allowed(CollectionOfOne(best), all, by: grammar) ?? allowed(0..<llama_token(all.count), all, by: grammar)
        guard let token else {
            throw LanguageModelError.brokenGrammar
        }
        llama_sampler_accept(grammar, token)
        return token
    }

    /// The likeliest of `tokens` that the form allows, nil when it allows none.
    private func allowed(
        _ tokens: some Collection<llama_token>, _ scores: UnsafeBufferPointer<Float>,
        by grammar: UnsafeMutablePointer<llama_sampler>
    ) -> llama_token? {
        var entries = tokens.map { llama_token_data(id: $0, logit: scores[Int($0)], p: 0) }
        return entries.withUnsafeMutableBufferPointer { entries in
            var list = llama_token_data_array(
                data: entries.baseAddress, size: entries.count, selected: -1, sorted: false)
            llama_sampler_apply(grammar, &list)
            let kept = UnsafeBufferPointer(start: list.data, count: list.size).filter { $0.logit > -.infinity }
            return kept.max { $0.logit < $1.logit }?.id
        }
    }
}

extension ChatPrompt {
    private static let instructionsMark = "@@instructions@@"
    private static let textMark = "@@text@@"

    /// Puts the request into the model's template and asks the model to answer at once, without thinking aloud first.
    init(_ request: LanguageRequest, template: String) throws {
        let rendered = try Self.render([("system", Self.instructionsMark), ("user", Self.textMark)], with: template)
        // Some templates have no place for instructions and leave them out.
        guard let instructions = rendered.range(of: Self.instructionsMark),
            let text = rendered.range(of: Self.textMark),
            instructions.upperBound <= text.lowerBound
        else {
            throw LanguageModelError.unknownTemplate
        }
        var ending = String(rendered[text.upperBound...])
        if template.contains("<think>") {
            ending += "<think>\n\n</think>\n\n"
        }
        pieces = [
            .markup(String(rendered[..<instructions.lowerBound])), .text(request.instructions),
            .markup(String(rendered[instructions.upperBound..<text.lowerBound])),
            .text(request.text + (request.question.isEmpty ? "" : "\n\n\(request.question)")),
            .markup(ending),
        ]
    }

    private static func render(_ messages: [(role: String, content: String)], with template: String) throws -> String {
        let strings = messages.flatMap { [strdup($0.role), strdup($0.content)] }
        defer { strings.forEach { free($0) } }
        let chat = stride(from: 0, to: strings.count, by: 2).map { index in
            llama_chat_message(role: UnsafePointer(strings[index]), content: UnsafePointer(strings[index + 1]))
        }
        var buffer = [CChar](repeating: 0, count: 4096)
        let count = Int(
            llama_chat_apply_template(template, chat, chat.count, true, &buffer, Int32(buffer.count)))
        guard count > 0, count <= buffer.count else {
            throw LanguageModelError.unknownTemplate
        }
        return LanguageEngine.text(buffer.prefix(count).map { UInt8(bitPattern: $0) })
    }
}
