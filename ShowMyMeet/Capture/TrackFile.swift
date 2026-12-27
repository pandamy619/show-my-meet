import Foundation

/// A mono 16 kHz Float32 CAF file, what speech recognition needs.
///
/// Written by hand rather than with AVAudioFile, so every sample is on disk as soon as it is written: transcription
/// reads the file while it grows, and a crash loses nothing. Uncompressed, because Float32 keeps quiet calls intact (a
/// tap can be six times quieter than the app).
enum TrackFile {
    /// Everything before the samples: file header, format, and a data chunk of unknown size, which CAF allows for a
    /// file that is still being written.
    static let header: Data = {
        var data = Data("caff".utf8)
        func add<Value: FixedWidthInteger>(_ value: Value) {
            withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
        }
        add(UInt16(1))
        add(UInt16(0))
        data.append(Data("desc".utf8))
        add(Int64(32))
        add(TrackWriter.sampleRate.bitPattern)
        data.append(Data("lpcm".utf8))
        add(UInt32(3))  // float, little endian
        add(UInt32(4))  // bytes per packet
        add(UInt32(1))  // frames per packet
        add(UInt32(1))  // channels
        add(UInt32(32))  // bits
        data.append(Data("data".utf8))
        add(Int64(-1))
        add(UInt32(0))  // edit count
        return data
    }()
}

final class TrackFileWriter: SampleSink {
    private let handle: FileHandle

    init(at url: URL) throws {
        try TrackFile.header.write(to: url)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    func write(_ samples: [Float]) throws {
        try handle.write(contentsOf: samples.withUnsafeBytes { Data($0) })
    }

    func close() {
        try? handle.close()
    }
}

/// Reads a track, also while it is being written.
struct TrackFileReader {
    private let handle: FileHandle

    /// nil when there is no such file (yet).
    init?(at url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        self.handle = handle
    }

    /// The samples from `frame` on, at most `count`; empty when the file ends there.
    func read(from frame: Int, count: Int) throws -> [Float] {
        let size = MemoryLayout<Float>.size
        try handle.seek(toOffset: UInt64(TrackFile.header.count + frame * size))
        guard let data = try handle.read(upToCount: count * size) else {
            return []
        }
        // The last sample may be half written.
        let whole = data.count / size * size
        var samples = [Float](repeating: 0, count: data.count / size)
        _ = samples.withUnsafeMutableBytes { data.prefix(whole).copyBytes(to: $0) }
        return samples
    }
}
