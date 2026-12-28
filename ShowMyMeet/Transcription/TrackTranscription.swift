import Foundation

/// Transcribes one track from its file, during the meeting or after it.
///
/// It only reads what recording has written, so it can fall behind, stop or crash without costing any sound.
struct TrackTranscription: Sendable {
    enum Output: Sendable, Equatable {
        case phrases([TranscriptPhrase])
        /// The phrase being spoken now; nil when there is none.
        case draft(TranscriptPhrase?)
    }

    /// Sound is looked at in tenths of a second.
    private static let block = 1600
    /// An app's track is digitally silent when nobody speaks. Quieter than this is not speech on any track.
    private static let silence: Float = 0.0001
    /// After this much silence the model rests until there is sound again.
    private static let rest = 20
    /// Blocks before the sound that woke it, so the first word is whole.
    private static let preRoll = 3
    private static let mostAtOnce = 10
    /// Words come this much later than they are said: a step of the model and the pause that ends a word.
    private static let delay: TimeInterval = 1.6

    let url: URL
    let recognizer: any SpeechRecognizing
    /// Whether the file is complete.
    let isEnded: @Sendable () -> Bool
    /// Waits for more sound.
    let wait: @Sendable () async throws -> Void

    func run(_ output: (Output) async -> Void) async throws {
        var session: Session?
        var phrases = PhraseBuilder()
        var quiet = 0
        var recent: [[Float]] = []
        var frame = 0
        var reader = TrackFileReader(at: url)

        while true {
            try Task.checkCancellation()
            // Asked before reading: what was written until then is still read.
            let ended = isEnded()
            if reader == nil {
                reader = TrackFileReader(at: url)
            }
            let samples = try reader?.read(from: frame, count: Self.block * Self.mostAtOnce) ?? []
            guard samples.count >= Self.block || ended else {
                try await wait()
                continue
            }
            guard !samples.isEmpty else {
                break
            }
            let usable = ended ? samples.count : samples.count / Self.block * Self.block
            for start in stride(from: 0, to: usable, by: Self.block) {
                let block = Array(samples[start..<min(start + Self.block, usable)])
                quiet = block.contains { abs($0) > Self.silence } ? 0 : quiet + 1
                if session == nil, quiet == 0 {
                    let before = recent.reduce(0) { $0 + $1.count }
                    let new = Session(
                        transcriber: try await recognizer.transcriber(),
                        start: Double(frame + start - before) / TrackWriter.sampleRate)
                    await report(try await new.append(recent.flatMap(\.self)), in: &phrases, to: output)
                    session = new
                }
                if let current = session {
                    await report(
                        try await current.append(block), in: &phrases,
                        heard: Double(frame + start + block.count) / TrackWriter.sampleRate, to: output)
                    if quiet >= Self.rest {
                        await report(try await current.finish(), in: &phrases, isOver: true, to: output)
                        session = nil
                    }
                }
                recent.append(block)
                recent.removeFirst(max(0, recent.count - Self.preRoll))
            }
            frame += usable
        }
        await report(try await session?.finish() ?? [], in: &phrases, isOver: true, to: output)
    }

    /// All phrases of a complete file.
    func phrases() async throws -> [TranscriptPhrase] {
        var found: [TranscriptPhrase] = []
        try await run { output in
            if case .phrases(let phrases) = output {
                found += phrases
            }
        }
        return found
    }

    private func report(
        _ words: [RecognizedWord], in phrases: inout PhraseBuilder, heard: TimeInterval? = nil,
        isOver: Bool = false, to output: (Output) async -> Void
    ) async {
        let before = phrases.draft
        var finished = phrases.add(words)
        if isOver {
            finished += phrases.flush()
        } else if let heard {
            finished += phrases.flush(ifSilentAt: heard - Self.delay)
        }
        if !finished.isEmpty {
            await output(.phrases(finished))
        }
        if phrases.draft != before {
            await output(.draft(phrases.draft))
        }
    }

    /// A stretch of sound between two silences, with the times of its words moved to the track's.
    private struct Session {
        let transcriber: any Transcriber
        let start: TimeInterval

        func append(_ samples: [Float]) async throws -> [RecognizedWord] {
            try await transcriber.append(samples).map(moved)
        }

        func finish() async throws -> [RecognizedWord] {
            try await transcriber.finish().map(moved)
        }

        private func moved(_ word: RecognizedWord) -> RecognizedWord {
            RecognizedWord(text: word.text, start: word.start + start, end: word.end + start)
        }
    }
}
