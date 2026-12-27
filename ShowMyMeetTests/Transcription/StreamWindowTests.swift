import Testing

@testable import ShowMyMeet

struct StreamWindowTests {
    private let shape = StreamWindow.Shape(past: 70, chunk: 2, future: 5)
    private let frame = StreamWindow.Shape.frameSamples

    /// Feeds a track of `total` samples in pieces and returns the frames decoded, as an encoder without surprises
    /// would report them.
    private func decodedFrames(total: Int, piece: Int) -> [Int] {
        var window = StreamWindow(shape: shape)
        var frames: [Int] = []
        func run(_ available: Int, isFinal: Bool) {
            while let step = window.next(available: available, isFinal: isFinal) {
                #expect(step.samples.count <= shape.samples)
                #expect(step.samples.lowerBound % frame == 0)
                let encoded = (step.samples.count + frame - 1) / frame
                if let new = window.newFrames(of: step, encoded: encoded) {
                    frames += new.map { $0 + step.firstFrame }
                }
                #expect(window.firstNeededSample <= step.samples.lowerBound)
            }
        }
        for available in stride(from: piece, to: total, by: piece) {
            run(available, isFinal: false)
        }
        run(total, isFinal: true)
        return frames
    }

    @Test(arguments: [1, 7 * 1280, 12_345, 160_000, 1_000_000])
    func everyFrameIsDecodedExactlyOnce(total: Int) {
        #expect(decodedFrames(total: total, piece: 1600) == Array(0..<((total + frame - 1) / frame)))
    }

    @Test func theFirstStepWaitsForTheChunkAndItsFuture() {
        var window = StreamWindow(shape: shape)
        #expect(window.next(available: 7 * frame - 1, isFinal: false) == nil)
        #expect(window.next(available: 7 * frame, isFinal: false)?.heldBack == 5)
        #expect(window.next(available: 9 * frame - 1, isFinal: false) == nil)
        #expect(window.next(available: 9 * frame, isFinal: false) != nil)
        #expect(abs(shape.latency - 0.56) < 0.001)
    }

    @Test func theEndIsReportedOnce() {
        var window = StreamWindow(shape: shape)
        _ = window.next(available: 7 * frame, isFinal: false)
        let last = window.next(available: 7 * frame, isFinal: true)
        #expect(last?.endsTrack == true)
        #expect(last?.heldBack == 0)
        #expect(window.next(available: 7 * frame, isFinal: true) == nil)
        var silent = StreamWindow(shape: shape)
        #expect(silent.next(available: 0, isFinal: true) == nil)
    }
}
