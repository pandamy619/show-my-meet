import Foundation

/// Which sound the encoder sees at each step and which of its frames are new.
///
/// The model re-encodes a window of past sound, a new chunk and a little of the future. Frames of the future part are
/// held back: the next step encodes them again with more context. After FluidAudio (THIRD_PARTY_NOTICES.md).
struct StreamWindow {
    /// Sizes in encoder frames of 80 ms.
    struct Shape: Equatable, Sendable {
        let past: Int
        let chunk: Int
        let future: Int

        static let frameSamples = 1280
        var samples: Int { (past + chunk + future) * Self.frameSamples }
        /// How far the text is behind the sound, not counting computation.
        var latency: TimeInterval { Double((chunk + future) * Self.frameSamples) / 16_000 }
    }

    struct Step: Equatable {
        /// Samples of the track to encode.
        let samples: Range<Int>
        /// The encoder frame of the track its first frame is.
        let firstFrame: Int
        let heldBack: Int
        let endsTrack: Bool
    }

    let shape: Shape
    private var consumed = 0
    private var decodedFrames = 0
    private var isFinished = false

    init(shape: Shape) {
        self.shape = shape
    }

    /// The first sample a later step may still need.
    var firstNeededSample: Int { max(0, consumed - shape.samples) }

    /// The next step for a track of `available` samples so far, or nil when it has to wait for more.
    mutating func next(available: Int, isFinal: Bool) -> Step? {
        guard !isFinished else {
            return nil
        }
        let chunk = shape.chunk * Shape.frameSamples
        let needed = consumed == 0 ? chunk + shape.future * Shape.frameSamples : chunk
        if consumed + needed <= available {
            consumed += needed
        } else if isFinal, available > 0 {
            // Also when no sound is left: the frames held back by the last step are still to be decoded.
            consumed = available
        } else {
            return nil
        }
        let endsTrack = isFinal && consumed >= available
        isFinished = endsTrack
        let start = max(0, consumed - shape.samples)
        let frame = (start + Shape.frameSamples - 1) / Shape.frameSamples
        return Step(
            samples: (frame * Shape.frameSamples)..<consumed, firstFrame: frame,
            heldBack: endsTrack ? 0 : shape.future, endsTrack: endsTrack)
    }

    /// The frames of the encoder's output that were not decoded yet.
    mutating func newFrames(of step: Step, encoded: Int) -> Range<Int>? {
        let start = decodedFrames - step.firstFrame
        let end = encoded - step.heldBack
        guard start >= 0, end > start else {
            return nil
        }
        decodedFrames += end - start
        return start..<end
    }
}
