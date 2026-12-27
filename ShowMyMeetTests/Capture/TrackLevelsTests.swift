import Testing

@testable import ShowMyMeet

struct TrackLevelsTests {
    @Test func loudnessIsMeasuredEverySecond() {
        var levels = TrackLevels()
        for level in [Float(0), 0.5, 0.1] {
            // In uneven pieces, as sound arrives.
            levels.add([Float](repeating: level, count: 5000))
            levels.add([Float](repeating: level, count: 11_000))
        }
        levels.add([Float](repeating: 1, count: 100))
        #expect(levels.seconds.count == 3)
        for (found, expected) in zip(levels.seconds, [Float(0), 0.5, 0.1]) {
            #expect(abs(found - expected) < 0.001)
        }
    }

    @Test func aQuietTrackIsAsTallAsALoudOne() {
        let loud: [Float] = [0, 0.2, 0.1, 0.2]
        let quiet = loud.map { $0 / 10 }
        let (one, two) = (MeetingLevels.bars(loud, count: 4), MeetingLevels.bars(quiet, count: 4))
        #expect(one == [0, 1, 0.5, 1])
        #expect(zip(one, two).allSatisfy { abs($0 - $1) < 0.001 })
    }

    @Test func aLongMeetingKeepsItsPeaksAndAShortOneFillsTheStrip() {
        var hour = [Float](repeating: 0.01, count: 3600)
        for index in 1800..<2000 {
            hour[index] = 0.3
        }
        let bars = MeetingLevels.bars(hour, count: 200)
        #expect(bars.count == 200)
        #expect(bars[105] == 1)
        #expect(bars[10] < 0.1)
        #expect(MeetingLevels.bars([0.1, 0.1], count: 6).count == 6)
        #expect(MeetingLevels.bars([], count: 3) == [0, 0, 0])
    }

    @Test func silenceStaysFlat() {
        #expect(MeetingLevels.bars([0.00001, 0.00002], count: 2).allSatisfy { $0 < 0.1 })
    }

    @Test(arguments: [(0.0, "0:00"), (125, "2:05"), (2052, "34:12"), (3852, "1:04:12"), (-3, "0:00")])
    func clock(seconds: Double, text: String) {
        #expect(MeetingClock.text(seconds) == text)
    }
}
