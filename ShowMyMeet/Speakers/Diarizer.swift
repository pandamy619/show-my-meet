import Accelerate
import Foundation

/// Who spoke when on one track.
struct Diarization: Sendable, Equatable {
    /// How strongly each speaker is heard in each frame, one row per speaker.
    var votes: [[Float]]
    /// The voice of each speaker, by the speaker's number.
    var prints: [VoicePrint]

    static let empty = Diarization(votes: [], prints: [])

    /// The speaker heard most between two times, nil when nobody is.
    func speaker(from start: TimeInterval, to end: TimeInterval) -> Int? {
        let first = max(0, Int(start / VoiceActivity.secondsPerFrame))
        let last = Int(end / VoiceActivity.secondsPerFrame)
        let sums = votes.map { row in
            first < row.count ? row[first...min(max(first, last), row.count - 1)].reduce(0, +) : 0
        }
        guard let best = sums.indices.max(by: { sums[$0] < sums[$1] }), sums[best] > 0 else {
            return nil
        }
        return best
    }
}

/// Separates the voices of a track: looks at overlapping windows, takes a print of every voice in each, and groups the
/// prints of one person. The idea is that of pyannote's pipeline, reduced to what a call needs.
///
/// It can follow a track while it is recorded: `advance` looks at the new sound, `result` groups all voices so far.
struct Diarizer: Sendable {
    struct Tuning: Sendable {
        /// Seconds between windows of ten seconds.
        var step = 2.5
        /// Prints of less clear speech than this do not start a speaker.
        var clearSpeech = 1.2
        /// Voices at least this alike are one person.
        var sameVoice: Float = 0.64
        /// Seconds of speech under which a voice is not known well: prints of so little differ even for one person.
        var littleSpeech = 10.0
        /// Such a voice is taken for another one it is at least this much like.
        var sameLittleVoice: Float = 0.5
        /// Two voices heard at least this long in one window are two people: the model compared them directly.
        var apart = 1.2
        /// Someone heard for less than this in the whole meeting is taken for the most similar other speaker.
        var shortestSpeaker = 2.0
    }

    /// One voice in one window.
    private struct Voice {
        let window: Int
        let index: Int
        let print: VoicePrint
        /// Seconds in which nobody else speaks.
        let clear: Double
    }

    let model: any VoiceAnalyzing
    var tuning = Tuning()
    private var activities: [VoiceActivity] = []
    private var voices: [Voice] = []

    init(model: any VoiceAnalyzing, tuning: Tuning = Tuning()) {
        self.model = model
        self.tuning = tuning
    }

    /// Windows looked at so far.
    var windows: Int { activities.count }

    /// Looks at the sound that was not looked at yet.
    /// - Parameters:
    ///   - isComplete: whether the track has ended, so its last window may be shorter than the others.
    ///   - read: samples of the track from a position on, at most as many as asked for.
    mutating func advance(isComplete: Bool, _ read: (_ from: Int, _ count: Int) throws -> [Float]) async throws {
        let step = Int(tuning.step * TrackWriter.sampleRate)
        var isAtEnd = false
        while !isAtEnd {
            try Task.checkCancellation()
            // A batch of windows at a time: a long meeting never has to be in memory as a whole.
            var batch: [[Float]] = []
            while batch.count < 32, !isAtEnd {
                let window = try read((activities.count + batch.count) * step, VoiceActivity.windowSamples)
                isAtEnd = window.count < VoiceActivity.windowSamples
                if !window.isEmpty, !isAtEnd || isComplete {
                    batch.append(window)
                }
            }
            for (window, activity) in zip(batch, try await model.activity(in: batch)) {
                voices += try await prints(of: activity, in: window, window: activities.count)
                activities.append(activity)
            }
        }
    }

    /// Who spoke when in the sound looked at so far.
    func result() -> Diarization {
        activities.isEmpty ? .empty : assemble(speakers: group())
    }

    private func prints(of activity: VoiceActivity, in window: [Float], window number: Int) async throws -> [Voice] {
        var found: [Voice] = []
        for index in 0..<VoiceActivity.voices where activity.speaks[index].contains(true) {
            let clear = (0..<VoiceActivity.frames).map { frame in
                activity.speaks[index][frame]
                    && !(0..<VoiceActivity.voices).contains { $0 != index && activity.speaks[$0][frame] }
            }
            let seconds = Double(clear.count(where: \.self)) * VoiceActivity.secondsPerFrame
            // Under a quarter of a second there is no voice to speak of, only noise.
            guard seconds >= 0.25 else {
                continue
            }
            let print = try await model.voicePrint(of: window, mask: clear.map { $0 ? 1 : 0 })
            found.append(Voice(window: number, index: index, print: print, clear: seconds))
        }
        return found
    }

    /// Average-linkage clustering: joins the two most similar groups until no two are alike enough.
    /// - Returns: the number of the speaker for every voice.
    private func group() -> [Int] {
        let sure = voices.indices.filter { voices[$0].clear >= tuning.clearSpeech }
        var groups = sure.map { [$0] }
        var sums = sure.map { voices[$0].print.values }
        func similarity(_ one: Int, _ two: Int) -> Float {
            vDSP.dot(sums[one], sums[two]) / Float(groups[one].count * groups[two].count)
        }
        // Follows nearest neighbours until two are each other's nearest: the same result as always joining the closest
        // pair, in quadratic time.
        var alive = Set(groups.indices)
        var done: [Int] = []
        var chain: [Int] = []
        while let start = chain.last ?? alive.min() {
            if chain.isEmpty {
                chain = [start]
            }
            let previous = chain.count > 1 ? chain[chain.count - 2] : nil
            var nearest = previous
            var best = previous.map { similarity(start, $0) } ?? -.infinity
            for other in alive where other != start && other != previous {
                let value = similarity(start, other)
                if value > best {
                    (nearest, best) = (other, value)
                }
            }
            guard let nearest, best >= tuning.sameVoice else {
                // Nothing is like the last of the chain, so it is complete; the ones before may still be joined.
                done.append(start)
                alive.remove(start)
                chain.removeLast()
                continue
            }
            if nearest == previous {
                groups[nearest] += groups[start]
                sums[nearest] = vDSP.add(sums[nearest], sums[start])
                alive.remove(start)
                chain.removeLast(2)
            } else {
                chain.append(nearest)
            }
        }
        return assign(to: done.map { groups[$0] })
    }

    /// Gives every voice, also the unsure ones, to the speaker it is most like. Numbers speakers by who spoke first.
    private func assign(to groups: [[Int]]) -> [Int] {
        var heard = joinLittleHeard(groups.map(speaker))
        let least = Int(tuning.shortestSpeaker / VoiceActivity.secondsPerFrame)
        let lasting = heard.filter { $0.frames.count >= least }
        heard = lasting.isEmpty ? heard.max { $0.frames.count < $1.frames.count }.map { [$0] } ?? [] : lasting
        heard.sort { ($0.frames.min() ?? 0) < ($1.frames.min() ?? 0) }
        let kept = heard.isEmpty && !voices.isEmpty ? [Array(voices.indices)] : heard.map(\.voices)
        let centers = kept.map { speaker($0).center }
        var speakers = [Int](repeating: 0, count: voices.count)
        for (speaker, group) in kept.enumerated() {
            for voice in group {
                speakers[voice] = speaker
            }
        }
        let settled = Set(kept.joined())
        for voice in voices.indices where !settled.contains(voice) {
            let likeness = centers.map { $0?.similarity(to: voices[voice].print) ?? -1 }
            speakers[voice] = likeness.indices.max { likeness[$0] < likeness[$1] } ?? 0
        }
        return speakers
    }

    /// The voices of one speaker and the frames of the track they are heard in.
    private struct Heard {
        let voices: [Int]
        let frames: Set<Int>
        /// Windows with enough of the speaker to tell them from someone else in the same window.
        let windows: Set<Int>
        let center: VoicePrint?
    }

    private func speaker(_ group: [Int]) -> Heard {
        // Windows overlap, so frames are counted by their place on the track, each once.
        Heard(
            voices: group, frames: Set(group.flatMap { frames(of: voices[$0]) }),
            windows: Set(group.filter { voices[$0].clear >= tuning.apart }.map { voices[$0].window }),
            center: VoicePrint.average(group.map { (voices[$0].print, Float(voices[$0].clear)) }))
    }

    /// Joins speakers heard only a little with the ones they are most like, the most similar pair first.
    private func joinLittleHeard(_ speakers: [Heard]) -> [Heard] {
        var speakers = speakers
        while true {
            let pairs = speakers.indices.flatMap { one in speakers.indices.dropFirst(one + 1).map { (one, $0) } }
            let likeness = pairs.map { littleLikeness(speakers[$0.0], speakers[$0.1]) }
            guard let best = likeness.indices.max(by: { likeness[$0] < likeness[$1] }),
                likeness[best] >= tuning.sameLittleVoice
            else {
                return speakers
            }
            let (one, two) = pairs[best]
            speakers[one] = speaker(speakers[one].voices + speakers[two].voices)
            speakers.remove(at: two)
        }
    }

    /// How alike two speakers are, -1 when both are known well or were heard side by side.
    private func littleLikeness(_ one: Heard, _ two: Heard) -> Float {
        let little = Int(tuning.littleSpeech / VoiceActivity.secondsPerFrame)
        guard min(one.frames.count, two.frames.count) < little, one.windows.isDisjoint(with: two.windows),
            let first = one.center, let second = two.center
        else {
            return -1
        }
        return first.similarity(to: second)
    }

    /// The first frame of a window on the track.
    private func offset(of window: Int) -> Int {
        Int((Double(window) * tuning.step / VoiceActivity.secondsPerFrame).rounded())
    }

    /// The frames of the track in which a voice speaks.
    private func frames(of voice: Voice) -> [Int] {
        let (offset, speaks) = (offset(of: voice.window), activities[voice.window].speaks[voice.index])
        return speaks.indices.filter { speaks[$0] }.map { offset + $0 }
    }

    private func assemble(speakers: [Int]) -> Diarization {
        let count = (speakers.max() ?? -1) + 1
        guard count > 0 else {
            return .empty
        }
        let length = offset(of: activities.count - 1) + VoiceActivity.frames
        var votes = [[Float]](repeating: [Float](repeating: 0, count: length), count: count)
        for (voice, speaker) in zip(voices, speakers) {
            for frame in frames(of: voice) {
                votes[speaker][frame] += 1
            }
        }
        let prints = (0..<count).compactMap { speaker in
            VoicePrint.average(
                zip(voices, speakers).filter { $0.1 == speaker }.map { ($0.0.print, Float($0.0.clear)) })
        }
        return prints.count == count ? Diarization(votes: votes, prints: prints) : .empty
    }
}
