import Foundation
import Synchronization

/// The recording of one meeting while it runs.
protocol MeetingCapturing: Sendable {
    func start() async throws
    func follow(_ processes: [UInt32]) async
    /// How loud the owner hears the call, from 0 to 1. The recording is not affected.
    func setVolume(_ volume: Float) async throws
    /// The loudness so far.
    func levels() async -> MeetingLevels
    func stop() async
}

/// Writes the app and the microphone of one meeting to two files.
///
/// Sound goes to disk first and waits for nothing: the sources only put chunks in a queue, and one task per track
/// writes them.
actor MeetingCapture: MeetingCapturing {
    typealias MakeSink = @Sendable (URL) throws -> any SampleSink

    private let meeting: UUID
    private let app: any AppAudioSource
    private let volume: any AppVolumeControlling
    private let microphone: MicrophoneRouter
    private let files: RecordingFiles
    private let makeSink: MakeSink
    private let now: @Sendable () -> TimeInterval
    private var tracks: [TrackRecording] = []

    init(
        meeting: UUID, app: any AppAudioSource, volume: any AppVolumeControlling, microphone: MicrophoneRouter,
        files: RecordingFiles,
        makeSink: @escaping MakeSink = { try TrackFileWriter(at: $0) },
        now: @escaping @Sendable () -> TimeInterval = { HostClock.now() }
    ) {
        self.meeting = meeting
        self.app = app
        self.volume = volume
        self.microphone = microphone
        self.files = files
        self.makeSink = makeSink
        self.now = now
    }

    /// Starts both tracks. Without the microphone the meeting is still recorded: the other side matters more than
    /// nothing. Without the app there is no meeting to record.
    func start() async throws {
        try files.prepare(meeting)
        let origin = now()
        let appTrack = TrackRecording(url: files.file(.app, of: meeting), origin: origin, makeSink: makeSink)
        let microphoneTrack = TrackRecording(
            url: files.file(.microphone, of: meeting), origin: origin, makeSink: makeSink)
        tracks = [appTrack, microphoneTrack]
        do {
            try await app.start { appTrack.add($0) }
        } catch {
            await finishTracks()
            throw error
        }
        // Not awaited: macOS may be asking the owner about the microphone, and the call goes on meanwhile.
        Task { [microphone, meeting] in
            do {
                try await microphone.add(meeting) { microphoneTrack.add($0) }
            } catch {
                AppLogger.capture.error("No microphone: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func follow(_ processes: [UInt32]) async {
        await app.follow(processes)
        await volume.follow(processes)
    }

    func setVolume(_ volume: Float) async throws {
        try await self.volume.set(volume)
    }

    func levels() -> MeetingLevels {
        guard tracks.count == 2 else {
            return .empty
        }
        return MeetingLevels(microphone: tracks[1].levels, app: tracks[0].levels)
    }

    func stop() async {
        await volume.stop()
        await app.stop()
        await microphone.remove(meeting)
        await finishTracks()
    }

    private func finishTracks() async {
        let end = now()
        for track in tracks {
            await track.finish(at: end)
        }
        do {
            try files.saveLevels(levels(), of: meeting)
        } catch {
            AppLogger.capture.error("Cannot save the levels: \(String(describing: error), privacy: .public)")
        }
        tracks = []
    }
}

/// A queue of sound and the task that writes it to one file.
private struct TrackRecording: Sendable {
    private let chunks: AsyncStream<AudioChunk>.Continuation
    private let end: AsyncStream<TimeInterval>.Continuation
    private let writing: Task<Void, Never>
    private let loudness = Loudness()

    private final class Loudness: Sendable {
        let seconds = Mutex<[Float]>([])
    }

    var levels: [Float] { loudness.seconds.withLock { $0 } }

    init(url: URL, origin: TimeInterval, makeSink: @escaping MeetingCapture.MakeSink) {
        let (stream, chunks) = AsyncStream.makeStream(of: AudioChunk.self)
        let (endStream, end) = AsyncStream.makeStream(of: TimeInterval.self)
        self.chunks = chunks
        self.end = end
        let loudness = loudness
        writing = Task.detached(priority: .userInitiated) {
            do {
                var writer = TrackWriter(sink: try makeSink(url), origin: origin)
                var shown = 0
                for await chunk in stream {
                    try writer.append(chunk)
                    if writer.levels.seconds.count != shown {
                        shown = writer.levels.seconds.count
                        loudness.seconds.withLock { $0 = writer.levels.seconds }
                    }
                }
                for await time in endStream {
                    try writer.finish(at: time)
                    loudness.seconds.withLock { $0 = writer.levels.seconds }
                    break
                }
            } catch {
                AppLogger.capture.error("A track stopped: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func add(_ chunk: AudioChunk) {
        chunks.yield(chunk)
    }

    /// Writes what is still queued, pads the file up to `time` and closes it.
    func finish(at time: TimeInterval) async {
        end.yield(time)
        end.finish()
        chunks.finish()
        await writing.value
    }
}
