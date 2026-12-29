import AVFoundation
import Synchronization

/// Where played sound goes. Mono at `TrackWriter.sampleRate`.
protocol SoundOutput: Sendable {
    func start() throws
    /// Returns when there is room for more, so the caller is never far ahead of what is heard.
    func play(_ samples: [Float]) async
    /// Returns when everything was heard.
    func finish() async
    func stop()
}

/// The Mac's speakers or headphones.
final class SpeakerOutput: SoundOutput {
    /// So many pieces wait their turn: enough to have no gaps.
    static let ahead = 3

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format: AVAudioFormat?
    private let state = Mutex((waiting: 0, stopped: false))

    init() {
        format = AVAudioFormat(standardFormatWithSampleRate: TrackWriter.sampleRate, channels: 1)
    }

    func start() throws {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        try engine.start()
        node.play()
    }

    func play(_ samples: [Float]) async {
        guard let format, !samples.isEmpty,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else {
            return
        }
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                channel.update(from: base, count: samples.count)
            }
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        state.withLock { $0.waiting += 1 }
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.state.withLock { $0.waiting -= 1 }
        }
        await wait(until: Self.ahead - 1)
    }

    func finish() async {
        await wait(until: 0)
    }

    /// Looks again and again rather than waiting for a call: when the headphones are taken off, the calls stop coming.
    private func wait(until most: Int) async {
        var patience = 200
        while patience > 0, !Task.isCancelled, state.withLock({ $0.waiting > most && !$0.stopped }) {
            try? await Task.sleep(for: .milliseconds(10))
            patience -= 1
        }
    }

    func stop() {
        state.withLock { $0.stopped = true }
        node.stop()
        engine.stop()
    }
}
