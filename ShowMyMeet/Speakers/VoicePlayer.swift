import AVFoundation
import Observation

/// A few seconds of a meeting in which one voice speaks.
struct VoiceSample: Sendable, Equatable {
    static let longest: TimeInterval = 8

    let meeting: UUID
    let start: TimeInterval
    let end: TimeInterval

    /// The longest line of the app's track among `lines`, nil when there is none.
    init?(meeting: UUID, lines: [TranscriptLine]) {
        let phrases = lines.filter { $0.track == .app }.map(\.phrase)
        guard let longest = phrases.max(by: { $0.end - $0.start < $1.end - $1.start }) else {
            return nil
        }
        self.meeting = meeting
        start = longest.start
        end = min(longest.end, longest.start + Self.longest)
    }
}

/// Plays a voice, so the owner can tell whose it is.
@MainActor
@Observable
final class VoicePlayer {
    /// The speaker or voice that is heard now.
    private(set) var playing: UUID?

    /// Plays whole meetings and single lines. Only one of the two is heard at a time.
    let meetings: MeetingPlayer

    @ObservationIgnored private let files: RecordingFiles
    @ObservationIgnored private var task: Task<Void, Never>?

    init(files: RecordingFiles) {
        self.files = files
        meetings = MeetingPlayer(files: files)
        meetings.onStart = { [weak self] in self?.stop() }
    }

    func canPlay(_ sample: VoiceSample) -> Bool {
        FileManager.default.fileExists(atPath: files.file(.app, of: sample.meeting).path)
    }

    /// Plays the sample, or stops it when it is the one being heard.
    func toggle(_ id: UUID, _ sample: VoiceSample) {
        let wasPlaying = playing == id
        stop()
        guard !wasPlaying else {
            return
        }
        meetings.pause()
        playing = id
        let url = files.file(.app, of: sample.meeting)
        task = Task { [weak self] in
            do {
                try await Self.play(url, sample)
            } catch {
                AppLogger.capture.error("Cannot play a voice: \(String(describing: error), privacy: .private)")
            }
            if !Task.isCancelled {
                self?.playing = nil
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        playing = nil
    }

    private static func play(_ url: URL, _ sample: VoiceSample) async throws {
        let rate = TrackWriter.sampleRate
        let samples =
            try TrackFileReader(at: url)?
            .read(from: Int(sample.start * rate), count: Int((sample.end - sample.start) * rate)) ?? []
        guard let engine = try start(samples) else {
            return
        }
        defer { engine.stop() }
        try? await Task.sleep(for: .seconds(Double(samples.count) / rate + 0.2))
    }

    /// - Returns: an engine that plays the samples until it is stopped.
    private static func start(_ samples: [Float]) throws -> AVAudioEngine? {
        guard !samples.isEmpty,
            let format = AVAudioFormat(standardFormatWithSampleRate: TrackWriter.sampleRate, channels: 1),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else {
            return nil
        }
        // A call can be recorded many times quieter than it was heard.
        let gain = loudness(samples)
        for (index, value) in samples.enumerated() {
            channel[index] = value * gain
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        player.scheduleBuffer(buffer, completionHandler: nil)
        player.play()
        return engine
    }

    /// Brings the loudest sample to half of full scale, but never makes noise out of silence.
    nonisolated static func loudness(_ samples: [Float]) -> Float {
        let peak = samples.reduce(0) { max($0, abs($1)) }
        return peak > 0.0005 ? min(0.5 / peak, 100) : 1
    }
}
