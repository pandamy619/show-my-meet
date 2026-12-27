import AVFoundation
import Testing

@testable import ShowMyMeet

struct TrackWriterTests {
    private func chunk(_ level: Float, at time: Double, seconds: Double, rate: Double = 16_000) -> AudioChunk {
        AudioChunk(samples: [Float](repeating: level, count: Int(seconds * rate)), sampleRate: rate, time: time)
    }

    @Test func gapsBecomeSilenceSoTheTimelineHolds() throws {
        let sink = MemorySink()
        var writer = TrackWriter(sink: sink, origin: 100)
        // The app was silent for 2.7 seconds first: what the recording of Spotify lost.
        try writer.append(chunk(0.5, at: 102.7, seconds: 1))
        try writer.append(chunk(0.25, at: 105, seconds: 1))
        try writer.finish(at: 108)
        #expect(abs(sink.seconds - 8) < 0.001)
        #expect(sink.level(1) == 0)
        #expect(sink.level(3) == 0.5)
        #expect(sink.level(4.5) == 0)
        #expect(sink.level(5.5) == 0.25)
        #expect(sink.level(7) == 0)
        #expect(sink.isClosed)
    }

    @Test func jitterBetweenBuffersIsNotAGap() throws {
        let sink = MemorySink()
        var writer = TrackWriter(sink: sink, origin: 0)
        for index in 0..<10 {
            try writer.append(chunk(0.5, at: Double(index) * 0.1 + 0.02, seconds: 0.1))
        }
        #expect(sink.samples.count == 16_000)
        #expect(sink.samples.allSatisfy { $0 == 0.5 })
    }

    @Test func aNewSampleRateKeepsLengthAndLevel() throws {
        let sink = MemorySink()
        var writer = TrackWriter(sink: sink, origin: 0)
        // 48 kHz, then AirPods switch to 24 kHz when the microphone comes on.
        for index in 0..<20 {
            try writer.append(chunk(0.5, at: Double(index) * 0.1, seconds: 0.1, rate: 48_000))
        }
        for index in 20..<40 {
            try writer.append(chunk(0.5, at: Double(index) * 0.1, seconds: 0.1, rate: 24_000))
        }
        try writer.finish(at: 4)
        #expect(abs(sink.seconds - 4) < TrackWriter.smallestGap)
        for time in [0.5, 1.5, 2.5, 3.5] {
            #expect(abs((sink.level(time) ?? 0) - 0.5) < 0.01)
        }
    }

    @Test func theFileIsReadableBeforeItIsClosed() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try CAFFile(at: url)
        for _ in 0..<20 {
            try file.write([Float](repeating: 0.0001, count: 16_000))
        }
        // As after a crash: nobody closed it.
        let crashed = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: crashed) }
        try FileManager.default.copyItem(at: url, to: crashed)
        let read = try AVAudioFile(forReading: crashed)
        #expect(read.length >= 10 * 16_000, "at most 10 seconds may be lost")
        file.close()
        #expect(try AVAudioFile(forReading: url).length == 20 * 16_000)
    }

    @Test func stereoIsAveraged() throws {
        let format = try #require(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2))
        buffer.frameLength = 2
        let data = try #require(buffer.floatChannelData)
        for (index, value) in [Float(0), 1, 0.5, 0.5].enumerated() {
            data[0][index] = value
        }
        #expect(AudioChunk(buffer, time: 1)?.samples == [0.5, 0.5])
    }
}
