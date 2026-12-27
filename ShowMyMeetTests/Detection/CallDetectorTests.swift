import Foundation
import Testing

@testable import ShowMyMeet

struct CallDetectorTests {
    private struct Step {
        let time: Double
        let microphone: Bool
        let sound: Bool

        init(_ time: Double, _ microphone: Bool, _ sound: Bool) {
            self.time = time
            self.microphone = microphone
            self.sound = sound
        }
    }

    /// Runs the detector over steps, half a second apart in between, and names the events with their times.
    private func events(_ steps: [Step], until end: Double) -> [String] {
        var detector = CallDetector()
        var found: [String] = []
        for time in stride(from: 0.0, through: end, by: 0.5) {
            guard let step = steps.last(where: { $0.time <= time }) else {
                continue
            }
            let app = AudioApp.fake(microphone: step.microphone, sound: step.sound)
            for event in detector.update([app], at: .start.addingTimeInterval(time)) {
                switch event {
                case .began: found.append("began \(time)")
                case .confirmed: found.append("confirmed \(time)")
                case .discarded: found.append("discarded \(time)")
                case .ended: found.append("ended \(time)")
                }
            }
        }
        return found
    }

    /// The first real call, Telegram on 2026-12-27: ringing, talking, hanging up.
    @Test func ringingIsNotACallAndTheStartIsNotLost() {
        let steps = [Step(0, false, true), Step(8, true, true), Step(21, false, false)]
        #expect(events(steps, until: 90) == ["began 8.0", "confirmed 11.0", "ended 80.5"])
    }

    @Test func musicIsNeverACall() {
        #expect(events([Step(0, false, true)], until: 600).isEmpty)
    }

    @Test func dictationIsNeverACall() {
        #expect(events([Step(0, true, false)], until: 600).isEmpty)
    }

    @Test func aShortSignalIsDiscarded() {
        #expect(events([Step(0, true, true), Step(2, false, true)], until: 60) == ["began 0.0", "discarded 2.0"])
    }

    @Test func mutingTheMicrophoneDoesNotEndTheCall() {
        let steps = [Step(0, true, true), Step(10, false, true), Step(200, true, true)]
        #expect(events(steps, until: 400) == ["began 0.0", "confirmed 3.0"])
    }

    @Test func soundWithoutTheMicrophoneEndsTheCallInTheEnd() {
        // The meeting in the browser is over, music in another tab goes on.
        #expect(
            events([Step(0, true, true), Step(10, false, true)], until: 600) == [
                "began 0.0", "confirmed 3.0", "ended 309.5",
            ])
    }

    @Test func aShortSilenceDoesNotEndTheCall() {
        let steps = [Step(0, true, true), Step(10, false, false), Step(60, true, true)]
        #expect(events(steps, until: 100) == ["began 0.0", "confirmed 3.0"])
    }

    @Test func quittingTheAppEndsTheCallAndARestartDoesNot() {
        var detector = CallDetector()
        let app = AudioApp.fake(microphone: true, sound: true)
        _ = detector.update([app], at: .start)
        #expect(detector.update([app], at: .start.addingTimeInterval(3)) == [.confirmed(app)])
        #expect(detector.update([], at: .start.addingTimeInterval(5)).isEmpty)
        #expect(detector.update([app], at: .start.addingTimeInterval(6)).isEmpty)
        #expect(detector.update([], at: .start.addingTimeInterval(10)).isEmpty)
        #expect(detector.update([], at: .start.addingTimeInterval(11)) == [.ended(appID: app.id)])
    }

    @Test func twoCallsAreIndependent() {
        var detector = CallDetector()
        let one = AudioApp.fake(.telegram, microphone: true, sound: true)
        let two = AudioApp.fake(.link, microphone: true, sound: true)
        #expect(detector.update([one], at: .start) == [.began(one)])
        #expect(detector.update([one, two], at: .start.addingTimeInterval(3)) == [.confirmed(one), .began(two)])
        #expect(detector.update([one, two], at: .start.addingTimeInterval(6)) == [.confirmed(two)])
    }
}
