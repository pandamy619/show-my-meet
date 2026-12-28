import Foundation
import Testing

@testable import ShowMyMeet

struct SpeechFeaturesTests {
    private func tone(_ frequency: Double, samples: Int) -> [Float] {
        (0..<samples).map { Float(0.5 * sin(2 * .pi * frequency * Double($0) / 16_000)) }
    }

    @Test func framesComeEveryTenMilliseconds() throws {
        #expect(SpeechFeatures.samples(frames: 1) == 320)
        #expect(SpeechFeatures.samples(frames: 64) == 10_400)
        let features = try SpeechFeatures()
        #expect(features.compute(tone(500, samples: 10_400)[...]).count == 64 * SpeechFeatures.bands)
        #expect(features.compute([0, 0]).isEmpty)
    }

    @Test func aToneIsLoudestInItsOwnBand() throws {
        // On the HTK scale 1 kHz is 1000 of 2840 mel: band 65 * 1000 / 2840 - 1.
        let values = try SpeechFeatures().compute(tone(1000, samples: 1600)[...])
        let frames = values.count / SpeechFeatures.bands
        let middle = (0..<SpeechFeatures.bands).map { values[$0 * frames + frames / 2] }
        #expect(middle.indices.max { middle[$0] < middle[$1] } == 22)
    }

    @Test func silenceIsTheQuietestValueAndNotInfinite() throws {
        let values = try SpeechFeatures().compute([Float](repeating: 0, count: 1600)[...])
        #expect(values.allSatisfy { abs($0 - log(1e-9)) < 0.001 })
    }

    @Test func aPieceOfLongerSoundGivesTheSameFrames() throws {
        let sound = tone(300, samples: 4800)
        let features = try SpeechFeatures()
        #expect(features.compute(sound[1600..<3200]) == features.compute(Array(sound[1600..<3200])[...]))
    }
}
