import Foundation

/// How loud a track was, second by second, for the strip of a meeting.
struct TrackLevels: Sendable, Equatable {
    private static let second = Int(TrackWriter.sampleRate)

    /// The loudness (root mean square) of every complete second.
    private(set) var seconds: [Float] = []
    private var energy: Float = 0
    private var count = 0

    mutating func add(_ samples: [Float]) {
        for sample in samples {
            energy += sample * sample
            count += 1
            if count == Self.second {
                seconds.append((energy / Float(count)).squareRoot())
                energy = 0
                count = 0
            }
        }
    }
}

struct MeetingLevels: Sendable, Equatable, Codable {
    var microphone: [Float]
    var app: [Float]

    static let empty = MeetingLevels(microphone: [], app: [])

    /// Bars for a strip of a given width, from 0 to 1. Each track is scaled by its own loud speech: in a call the
    /// others are about 20 dB quieter than the owner and would not be seen next to them.
    static func bars(_ seconds: [Float], count: Int) -> [Float] {
        guard !seconds.isEmpty, count > 0 else {
            return [Float](repeating: 0, count: max(count, 0))
        }
        let sorted = seconds.sorted()
        let loud = max(sorted[Int(Double(sorted.count - 1) * 0.95)], 0.0005)
        return (0..<count).map { index in
            let start = index * seconds.count / count
            let end = max(start + 1, (index + 1) * seconds.count / count)
            let peak = seconds[start..<min(end, seconds.count)].max() ?? 0
            return min(1, peak / loud)
        }
    }
}
