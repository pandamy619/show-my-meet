import AVFoundation
import Foundation

/// A piece of mono sound.
struct AudioChunk: Sendable, Equatable {
    var samples: [Float]
    let sampleRate: Double
    /// When its first sample was captured, in seconds of the host clock (`HostClock`).
    let time: TimeInterval

    init(samples: [Float], sampleRate: Double, time: TimeInterval) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.time = time
    }

    /// Averages the channels of a buffer. nil for an empty buffer or one that is not Float32.
    init?(_ buffer: AVAudioPCMBuffer, time: TimeInterval) {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else {
            return nil
        }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        let interleaved = buffer.format.isInterleaved
        var mono = [Float](repeating: 0, count: frames)
        for channel in 0..<channels {
            let source = interleaved ? data[0] + channel : data[channel]
            let step = interleaved ? channels : 1
            for frame in 0..<frames {
                mono[frame] += source[frame * step]
            }
        }
        if channels > 1 {
            for frame in 0..<frames {
                mono[frame] /= Float(channels)
            }
        }
        self.init(samples: mono, sampleRate: buffer.format.sampleRate, time: time)
    }
}

/// The clock Core Audio stamps buffers with. It stands still while the Mac sleeps.
enum HostClock {
    static func now() -> TimeInterval {
        seconds(mach_absolute_time())
    }

    static func seconds(_ hostTime: UInt64) -> TimeInterval {
        AVAudioTime.seconds(forHostTime: hostTime)
    }
}

/// Something that delivers sound: a tap on an app, the microphone, a test.
protocol AudioSource: Sendable {
    /// `deliver` is called on a queue of the source and must return quickly.
    func start(_ deliver: @escaping @Sendable (AudioChunk) -> Void) async throws
    func stop() async
}

/// An audio source that records an app and follows it when its audio processes change.
protocol AppAudioSource: AudioSource {
    func follow(_ processes: [UInt32]) async
}
