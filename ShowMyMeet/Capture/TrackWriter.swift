import AVFoundation
import Foundation

/// Where the samples of a track go.
protocol SampleSink {
    func write(_ samples: [Float]) throws
    func close()
}

/// A mono 16 kHz Float32 CAF file, what speech recognition needs. Uncompressed: it stays readable if the app crashes,
/// and Float32 keeps quiet calls intact (a tap can be six times quieter than the app).
final class CAFFile: SampleSink {
    private let file: AVAudioFile

    init(at url: URL) throws {
        file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: TrackWriter.sampleRate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func write(_ samples: [Float]) throws {
        guard !samples.isEmpty else {
            return
        }
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)),
            let data = buffer.floatChannelData
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                data[0].update(from: base, count: samples.count)
            }
        }
        try file.write(from: buffer)
    }

    func close() {
        file.close()
    }
}

/// Writes one track so that second N of the file is second N of the meeting.
///
/// Core Audio sends nothing while an app is silent, a device restarts, or the microphone belongs to another meeting.
/// Those gaps become silence, otherwise the two tracks of a call would drift apart.
struct TrackWriter: ~Copyable {
    static let sampleRate = 16_000.0
    /// Shorter gaps are jitter between buffers, not missing sound.
    static let smallestGap = 0.1

    private let sink: any SampleSink
    private let origin: TimeInterval
    private var resampler: Resampler?
    private(set) var frames: Int64 = 0
    private(set) var levels = TrackLevels()

    /// - Parameter origin: the host clock second the meeting began.
    init(sink: any SampleSink, origin: TimeInterval) {
        self.sink = sink
        self.origin = origin
    }

    mutating func append(_ chunk: AudioChunk) throws {
        try fill(until: chunk.time)
        if resampler?.inputRate != chunk.sampleRate {
            resampler = try Resampler(from: chunk.sampleRate, to: Self.sampleRate)
        }
        guard let samples = try resampler?.convert(chunk.samples) else {
            return
        }
        try sink.write(samples)
        levels.add(samples)
        frames += Int64(samples.count)
    }

    /// Ends the track at `time`, so both tracks of a meeting are equally long.
    mutating func finish(at time: TimeInterval) throws {
        defer {
            sink.close()
        }
        try fill(until: time)
    }

    private mutating func fill(until time: TimeInterval) throws {
        var missing = Int64(((time - origin) * Self.sampleRate).rounded()) - frames
        guard Double(missing) > Self.smallestGap * Self.sampleRate else {
            return
        }
        let second = Int64(Self.sampleRate)
        while missing > 0 {
            let count = min(missing, second)
            let silence = [Float](repeating: 0, count: Int(count))
            try sink.write(silence)
            levels.add(silence)
            frames += count
            missing -= count
        }
    }
}

/// Converts the sample rate of a continuous stream.
final class Resampler {
    let inputRate: Double
    private let converter: AVAudioConverter?
    private let input: AVAudioFormat
    private let output: AVAudioFormat

    init(from inputRate: Double, to outputRate: Double) throws {
        guard let input = AVAudioFormat(standardFormatWithSampleRate: inputRate, channels: 1),
            let output = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: 1)
        else {
            throw CocoaError(.featureUnsupported)
        }
        self.inputRate = inputRate
        self.input = input
        self.output = output
        if inputRate == outputRate {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: input, to: output) else {
                throw CocoaError(.featureUnsupported)
            }
            // Without it the converter would swallow the first samples to warm up its filter.
            converter.primeMethod = .none
            self.converter = converter
        }
    }

    func convert(_ samples: [Float]) throws -> [Float] {
        guard let converter else {
            return samples
        }
        let capacity = Double(samples.count) * output.sampleRate / input.sampleRate + 64
        guard !samples.isEmpty,
            let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(samples.count)),
            let target = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(capacity)),
            let sourceData = source.floatChannelData, let targetData = target.floatChannelData
        else {
            return []
        }
        source.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() {
            sourceData[0][index] = sample
        }
        let feed = Feed(source)
        var failure: NSError?
        let status = converter.convert(to: target, error: &failure) { _, inputStatus in
            feed.next(inputStatus)
        }
        if status == .error {
            throw failure ?? CocoaError(.featureUnsupported)
        }
        return Array(UnsafeBufferPointer(start: targetData[0], count: Int(target.frameLength)))
    }

    /// Hands the converter one buffer, then says there is no more for now. Used only inside one `convert` call.
    private final class Feed: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?

        init(_ buffer: AVAudioPCMBuffer) {
            self.buffer = buffer
        }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            defer {
                buffer = nil
            }
            status.pointee = buffer == nil ? .noDataNow : .haveData
            return buffer
        }
    }
}
