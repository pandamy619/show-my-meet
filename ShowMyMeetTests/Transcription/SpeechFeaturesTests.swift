import Foundation
import Testing

@testable import ShowMyMeet

struct SpeechFeaturesTests {
    private func tone(_ frequency: Double, seconds: Double, level: Double = 0.5) -> [Float] {
        (0..<Int(seconds * 16_000)).map { Float(level * sin(2 * .pi * frequency * Double($0) / 16_000)) }
    }

    @Test func soundIsNormalisedAndSilenceStaysZero() throws {
        let features = try SpeechFeatures(samples: 32_000)
        #expect(features.frames == 201)
        let noise = (0..<16_000).map { Float((($0 * 7919) % 1000)) / 1000 - 0.5 }
        let (values, valid) = features.compute(noise[...], endsTrack: false)
        #expect(valid == 100)
        for band in [0, 40, 127] {
            let row = values[(band * 201)..<((band + 1) * 201)]
            let sound = row.prefix(100)
            let mean = sound.reduce(0, +) / 100
            let deviation = (sound.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / 99).squareRoot()
            #expect(abs(mean) < 0.001)
            #expect(abs(deviation - 1) < 0.01)
            #expect(row.dropFirst(100).allSatisfy { $0 == 0 })
        }
    }

    @Test func aToneIsLoudestInItsOwnBand() throws {
        // Half a second of silence, then the tone: its band changes most, so it deviates least from two levels.
        let features = try SpeechFeatures(samples: 32_000)
        let sound = [Float](repeating: 0, count: 16_000) + tone(1000, seconds: 1)
        let values = features.compute(sound[...], endsTrack: false).values
        // 1 kHz is mel 15 of 45.2 on the Slaney scale: band 128 * 15 / 45.2.
        let row = values[(42 * 201)..<(43 * 201)].map { $0 }
        #expect(row[50] < -0.9)
        #expect(row[150] > 0.9)
    }

    @Test func theLastFramesOfATrackKeepItsPunctuation() {
        let total = 617
        for samples in stride(from: 160, to: 98_560, by: 160) {
            let count = SpeechFeatures.validFrames(samples: samples, total: total, endsTrack: true)
            #expect(!((count - 1) % 8 + 1 > 6))
        }
        #expect(SpeechFeatures.validFrames(samples: 1600, total: total, endsTrack: false) == 10)
        #expect(SpeechFeatures.validFrames(samples: 0, total: total, endsTrack: true) == 0)
    }
}
