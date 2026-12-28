import Foundation
import Synchronization

@testable import ShowMyMeet

struct FakeFailure: Error {}

/// A source the test speaks into.
final class FakeSource: AppAudioSource {
    private struct State {
        var deliver: (@Sendable (AudioChunk) -> Void)?
        var starts = 0
        var stops = 0
        var followed: [[UInt32]] = []
    }

    private let state = Mutex(State())
    private let failure: FakeFailure?

    init(failure: FakeFailure? = nil) {
        self.failure = failure
    }

    var starts: Int { state.withLock { $0.starts } }
    var stops: Int { state.withLock { $0.stops } }
    var followed: [[UInt32]] { state.withLock { $0.followed } }

    func start(_ deliver: @escaping @Sendable (AudioChunk) -> Void) async throws {
        state.withLock { $0.starts += 1 }
        if let failure {
            throw failure
        }
        state.withLock { $0.deliver = deliver }
    }

    func stop() async {
        state.withLock {
            $0.stops += 1
            $0.deliver = nil
        }
    }

    func follow(_ processes: [UInt32]) async {
        state.withLock { $0.followed.append(processes) }
    }

    /// `seconds` of a constant level at 16 kHz.
    func speak(_ level: Float, at time: TimeInterval, seconds: Double) {
        let samples = [Float](repeating: level, count: Int(seconds * 16_000))
        state.withLock { $0.deliver }?(AudioChunk(samples: samples, sampleRate: 16_000, time: time))
    }
}

/// Remembers the volumes it was given.
actor FakeVolume: AppVolumeControlling {
    private(set) var log: [String] = []

    func set(_ volume: Float) { log.append("\(volume)") }
    func follow(_ processes: [UInt32]) { log.append("follow \(processes)") }
    func stop() { log.append("stop") }
}

/// Keeps what a track wrote.
final class MemorySink: SampleSink, Sendable {
    private let state = Mutex((samples: [Float](), closed: false, writesLeft: Int.max))

    init(writesLeft: Int = .max) {
        state.withLock { $0.writesLeft = writesLeft }
    }

    var samples: [Float] { state.withLock { $0.samples } }
    var isClosed: Bool { state.withLock { $0.closed } }
    var seconds: Double { Double(samples.count) / TrackWriter.sampleRate }

    /// The level in the middle of second `index`.
    func level(_ time: Double) -> Float? {
        let samples = samples
        let index = Int(time * TrackWriter.sampleRate)
        return samples.indices.contains(index) ? samples[index] : nil
    }

    func write(_ samples: [Float]) throws {
        try state.withLock {
            guard $0.writesLeft > 0 else {
                throw FakeFailure()
            }
            $0.writesLeft -= 1
            $0.samples += samples
        }
    }

    func close() {
        state.withLock { $0.closed = true }
    }
}

extension AudioApp {
    static func fake(
        _ source: SourceApp = .telegram, microphone: Bool = false, sound: Bool = false, processes: [UInt32] = [1]
    ) -> AudioApp {
        AudioApp(
            id: "/Applications/\(source.name).app", source: source, processes: processes, usesMicrophone: microphone,
            playsSound: sound)
    }
}
