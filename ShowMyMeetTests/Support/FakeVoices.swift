import Foundation
import Synchronization

@testable import ShowMyMeet

/// Hears a different voice for every level: the person of level 0.1, of 0.2 and so on, one at a time.
final class FakeVoices: VoiceAnalyzing {
    private let failures: Mutex<Int>

    /// - Parameter failures: how many times it fails before it works.
    init(failures: Int = 0) {
        self.failures = Mutex(failures)
    }

    static func voice(_ level: Int) -> VoicePrint {
        guard let print = VoicePrint((0..<10).map { $0 == level ? 1 : 0 }) else {
            fatalError("a print of a level from 0 to 9 has a direction")
        }
        return print
    }

    /// Traits clear enough that even two remarks show whether they are one person's.
    static func traits(_ values: [Int: Float]) -> VoiceTraits {
        VoiceTraits(values: (0..<100).map { 100 * (values[$0] ?? 0) }, spread: [Float](repeating: 10, count: 100))
    }

    private static func level(_ window: [Float], _ frame: Int) -> Int {
        let sample = (2 * frame + 1) * VoiceActivity.windowSamples / (2 * VoiceActivity.frames)
        return sample < window.count ? Int((window[sample] * 10).rounded()) : 0
    }

    func activity(in windows: [[Float]]) async throws -> [VoiceActivity] {
        let fails = failures.withLock { left in
            left -= 1
            return left >= 0
        }
        if fails {
            throw FakeFailure()
        }
        return windows.map { window in
            let levels = (0..<VoiceActivity.frames).map { Self.level(window, $0) }
            var voices: [Int] = []
            for level in levels where level > 0 && !voices.contains(level) {
                voices.append(level)
            }
            return VoiceActivity(
                speaks: (0..<VoiceActivity.voices).map { index in
                    levels.map { index < voices.count && $0 == voices[index] }
                })
        }
    }

    func voice(in window: [Float], mask: [Float]) async throws -> HeardVoice {
        let level = mask.firstIndex(of: 1).map { Self.level(window, $0) } ?? 0
        return HeardVoice(print: Self.voice(level), traits: Self.traits([level: 1]))
    }
}

extension Diarization {
    /// One voice for each line, given by its numbers. Equal numbers are one speaker.
    static func turns(_ voices: [[Float]], at lines: [TranscriptLine]) -> Diarization {
        var heard = Diarization.empty
        var known: [[Float]] = []
        let frames = Int((lines.map(\.phrase.end).max() ?? 0) / VoiceActivity.secondsPerFrame) + 1
        for (voice, line) in zip(voices, lines) {
            let speaker = known.firstIndex(of: voice) ?? known.count
            if speaker == known.count, let print = VoicePrint(voice) {
                known.append(voice)
                heard.prints.append(print)
                heard.votes.append([Float](repeating: 0, count: frames))
            }
            let first = Int(line.phrase.start / VoiceActivity.secondsPerFrame)
            let last = Int(line.phrase.end / VoiceActivity.secondsPerFrame)
            for frame in first..<max(first, last) {
                heard.votes[speaker][frame] = 1
            }
        }
        return heard
    }
}
