import Foundation
import Observation

/// Plays a recorded meeting: all of it from any place, both sides together, or one line with only the side that says
/// it.
@MainActor
@Observable
final class MeetingPlayer {
    /// The meeting that is heard or was paused.
    private(set) var meeting: UUID?
    private(set) var isPlaying = false
    /// Seconds from the beginning of the meeting.
    private(set) var position: TimeInterval = 0
    /// The line that is played alone.
    private(set) var line: UUID?
    /// The line that is being said, for the transcript to show.
    private(set) var spoken: UUID?

    /// Sound that is played at once. Short, so that a click is followed at once.
    private static let piece: TimeInterval = 0.2
    /// Word times are not exact.
    private static let margin: TimeInterval = 0.25

    @ObservationIgnored private let files: RecordingFiles
    @ObservationIgnored private let makeOutput: @MainActor () -> any SoundOutput
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lines: [TranscriptLine] = []
    /// Called before something is heard.
    @ObservationIgnored var onStart: @MainActor () -> Void = {}

    init(files: RecordingFiles, makeOutput: @escaping @MainActor () -> any SoundOutput = { SpeakerOutput() }) {
        self.files = files
        self.makeOutput = makeOutput
    }

    /// Whether the sound is still there.
    func canPlay(_ meeting: UUID) -> Bool {
        Track.allCases.contains { FileManager.default.fileExists(atPath: files.file($0, of: meeting).path) }
    }

    func isPlaying(_ meeting: UUID) -> Bool { isPlaying && line == nil && self.meeting == meeting }

    /// Plays the meeting from a place on.
    /// - Parameter lines: to know which one is being said.
    func play(_ meeting: UUID, from start: TimeInterval, lines: [TranscriptLine]) {
        begin(meeting, lines: lines)
        run(meeting, Track.allCases, from: max(0, start), to: .infinity)
    }

    /// Plays one line, or stops it when it is being heard.
    func toggle(_ line: TranscriptLine, of meeting: UUID) {
        let wasPlaying = self.line == line.id && isPlaying
        stop()
        guard !wasPlaying else {
            return
        }
        begin(meeting, lines: [line])
        self.line = line.id
        let (start, end) = (line.phrase.start, max(line.phrase.end, line.phrase.start + 0.5))
        run(meeting, [line.track], from: max(0, start - Self.margin), to: end + Self.margin)
    }

    func pause() {
        task?.cancel()
        task = nil
        isPlaying = false
        spoken = nil
        if line != nil {
            line = nil
            meeting = nil
        }
    }

    func stop() {
        pause()
        meeting = nil
        position = 0
    }

    /// For tests: until the sound ends.
    func wait() async {
        await task?.value
    }

    private func begin(_ meeting: UUID, lines: [TranscriptLine]) {
        pause()
        onStart()
        self.meeting = meeting
        self.lines = lines
        isPlaying = true
    }

    private func run(_ meeting: UUID, _ tracks: [Track], from start: TimeInterval, to end: TimeInterval) {
        position = start
        let sound = MeetingSound(files: files, meeting: meeting, tracks: tracks)
        let output = makeOutput()
        task = Task {
            defer { output.stop() }
            do {
                try output.start()
                var place = start
                while !Task.isCancelled, place < end {
                    let samples = try await sound.read(from: place, seconds: min(Self.piece, end - place))
                    guard !samples.isEmpty, !Task.isCancelled else {
                        break
                    }
                    show(place)
                    await output.play(samples)
                    place += Double(samples.count) / TrackWriter.sampleRate
                }
                await output.finish()
            } catch {
                AppLogger.capture.error("Cannot play a meeting: \(String(describing: error), privacy: .private)")
            }
            if !Task.isCancelled {
                // At the end the next click begins anew.
                stop()
            }
        }
    }

    private func show(_ place: TimeInterval) {
        position = place
        let now = lines.last { $0.phrase.start <= place + Self.margin && $0.phrase.end >= place - Self.margin }?.id
        if now != spoken {
            spoken = now
        }
    }
}

/// The two tracks of a meeting as one sound, each as loud as the other.
actor MeetingSound {
    private let readers: [(reader: TrackFileReader, gain: Float)]

    init(files: RecordingFiles, meeting: UUID, tracks: [Track]) {
        let levels = files.levels(of: meeting)
        readers = tracks.compactMap { track in
            TrackFileReader(at: files.file(track, of: meeting)).map { reader in
                (reader, Self.gain(track == .app ? levels?.app : levels?.microphone))
            }
        }
    }

    /// Fewer samples than asked for where the meeting ends.
    func read(from start: TimeInterval, seconds: TimeInterval) throws -> [Float] {
        // Rounded: a sample left out or heard twice would click.
        let first = Int((start * TrackWriter.sampleRate).rounded())
        let count = Int((seconds * TrackWriter.sampleRate).rounded())
        var mixed: [Float] = []
        for (reader, gain) in readers {
            let samples = try reader.read(from: first, count: count)
            if samples.count > mixed.count {
                mixed += [Float](repeating: 0, count: samples.count - mixed.count)
            }
            for index in samples.indices {
                mixed[index] += samples[index] * gain
            }
        }
        return mixed.map { max(-1, min(1, $0)) }
    }

    /// Brings loud speech to about the same strength, whatever the call was recorded at. Never makes noise of silence.
    static func gain(_ seconds: [Float]?) -> Float {
        let sorted = (seconds ?? []).sorted()
        guard !sorted.isEmpty else {
            return 1
        }
        let loud = sorted[Int(Double(sorted.count - 1) * 0.95)]
        return loud > 0.0003 ? min(0.08 / loud, 100) : 1
    }
}
