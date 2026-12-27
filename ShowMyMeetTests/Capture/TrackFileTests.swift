import AVFoundation
import Testing

@testable import ShowMyMeet

struct TrackFileTests {
    private func withFile(_ body: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try body(url)
    }

    @Test func everySampleIsOnDiskAtOnceAndAnyPlayerReadsIt() throws {
        try withFile { url in
            let writer = try TrackFileWriter(at: url)
            let samples = (0..<4000).map { Float($0) / 4000 - 0.5 }
            try writer.write(samples)
            // Not closed: as during a meeting, or after a crash.
            let reader = try #require(TrackFileReader(at: url))
            #expect(try reader.read(from: 0, count: 10_000) == samples)
            #expect(try reader.read(from: 3990, count: 100) == Array(samples.suffix(10)))
            #expect(try reader.read(from: 4000, count: 100).isEmpty)
            let file = try AVAudioFile(forReading: url)
            #expect(file.length == 4000)
            #expect(file.fileFormat.sampleRate == 16_000)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4000))
            try file.read(into: buffer)
            let data = try #require(buffer.floatChannelData)
            #expect((0..<4000).allSatisfy { data[0][$0] == samples[$0] })
            try writer.write([1, 2])
            #expect(try reader.read(from: 4000, count: 100) == [1, 2])
            writer.close()
        }
    }

    @Test func aMissingOrTornFileIsNoError() throws {
        try withFile { url in
            #expect(TrackFileReader(at: url) == nil)
            try (TrackFile.header + Data([0, 0, 128, 63, 7, 7])).write(to: url)
            #expect(try TrackFileReader(at: url)?.read(from: 0, count: 10) == [1])
        }
    }
}
