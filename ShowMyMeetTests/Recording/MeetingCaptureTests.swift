import Foundation
import Synchronization
import Testing

@testable import ShowMyMeet

struct MeetingCaptureTests {
    /// Sinks by the file they stand for.
    private final class Sinks: Sendable {
        let byName = Mutex<[String: MemorySink]>([:])
        let appWrites: Int

        init(appWrites: Int = .max) {
            self.appWrites = appWrites
        }

        func make(_ url: URL) -> MemorySink {
            let sink = MemorySink(writesLeft: url.lastPathComponent == "app.caf" ? appWrites : .max)
            byName.withLock {
                $0["\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)"] = sink
            }
            return sink
        }

        func sink(_ track: Track, _ meeting: UUID) throws -> MemorySink {
            try #require(byName.withLock { $0["\(meeting.uuidString)/\(track.rawValue).caf"] })
        }
    }

    private let files = RecordingFiles(
        root: FileManager.default.temporaryDirectory.appending(path: "capture-\(UUID().uuidString)"))

    private func capture(
        _ meeting: UUID, _ app: FakeSource, _ router: MicrophoneRouter, _ sinks: Sinks, clock: Mutex<Double>.Box,
        volume: FakeVolume = FakeVolume()
    ) -> MeetingCapture {
        MeetingCapture(
            meeting: meeting, app: app, volume: volume, microphone: router, files: files,
            makeSink: { sinks.make($0) },
            now: { clock.value })
    }

    /// The microphone is added without waiting for it.
    private func untilStarted(_ source: FakeSource) async {
        while source.starts == 0 {
            await Task.yield()
        }
        await Task.yield()
    }

    @Test func bothTracksAreEquallyLongAndSeparate() async throws {
        defer { try? FileManager.default.removeItem(at: files.root) }
        let (meeting, app, microphone, sinks) = (UUID(), FakeSource(), FakeSource(), Sinks())
        let clock = Mutex<Double>.Box(100)
        let capture = capture(meeting, app, MicrophoneRouter(source: microphone), sinks, clock: clock)
        try await capture.start()
        await untilStarted(microphone)
        app.speak(0.1, at: 101, seconds: 2)
        microphone.speak(0.9, at: 104, seconds: 1)
        clock.value = 110
        await capture.stop()
        let (theirs, mine) = (try sinks.sink(.app, meeting), try sinks.sink(.microphone, meeting))
        #expect(theirs.samples.count == 160_000)
        #expect(mine.samples.count == 160_000)
        #expect([theirs.level(2), theirs.level(4.5), mine.level(2), mine.level(4.5)] == [0.1, 0, 0, 0.9])
        #expect(app.stops == 1)
        #expect(microphone.stops == 1)
    }

    @Test func theVolumeFollowsTheAppAndGoesBackAtTheEnd() async throws {
        defer { try? FileManager.default.removeItem(at: files.root) }
        let (volume, sinks) = (FakeVolume(), Sinks())
        let capture = capture(
            UUID(), FakeSource(), MicrophoneRouter(source: FakeSource()), sinks, clock: Mutex<Double>.Box(100),
            volume: volume)
        try await capture.start()
        try await capture.setVolume(0.5)
        await capture.follow([4, 5])
        await capture.stop()
        #expect(await volume.log == ["0.5", "follow [4, 5]", "stop"])
    }

    @Test func withoutTheMicrophoneTheCallIsStillRecorded() async throws {
        defer { try? FileManager.default.removeItem(at: files.root) }
        let (meeting, app, sinks) = (UUID(), FakeSource(), Sinks())
        let microphone = FakeSource(failure: FakeFailure())
        let clock = Mutex<Double>.Box(0)
        let capture = capture(meeting, app, MicrophoneRouter(source: microphone), sinks, clock: clock)
        try await capture.start()
        await untilStarted(microphone)
        app.speak(0.5, at: 0, seconds: 1)
        clock.value = 1
        await capture.stop()
        #expect(try sinks.sink(.app, meeting).level(0.5) == 0.5)
        #expect(try sinks.sink(.microphone, meeting).seconds == 1)
    }

    @Test func aFailingAppTrackDoesNotStopTheMicrophone() async throws {
        defer { try? FileManager.default.removeItem(at: files.root) }
        let (meeting, app, microphone, sinks) = (UUID(), FakeSource(), FakeSource(), Sinks(appWrites: 1))
        let clock = Mutex<Double>.Box(0)
        let capture = capture(meeting, app, MicrophoneRouter(source: microphone), sinks, clock: clock)
        try await capture.start()
        await untilStarted(microphone)
        for second in 0..<3 {
            app.speak(0.5, at: Double(second), seconds: 1)
            microphone.speak(0.9, at: Double(second), seconds: 1)
        }
        clock.value = 3
        await capture.stop()
        #expect(try sinks.sink(.app, meeting).seconds == 1)
        #expect(try sinks.sink(.microphone, meeting).seconds == 3)
    }

    @Test func theOwnerIsHeardOnlyInTheSelectedCall() async throws {
        defer { try? FileManager.default.removeItem(at: files.root) }
        let (one, two, microphone, sinks) = (UUID(), UUID(), FakeSource(), Sinks())
        let clock = Mutex<Double>.Box(0)
        let router = MicrophoneRouter(source: microphone)
        try await router.add(one) { _ in }
        await router.remove(one)
        #expect(microphone.stops == 1)

        let first = capture(one, FakeSource(), router, sinks, clock: clock)
        let second = capture(two, FakeSource(), router, sinks, clock: clock)
        try await first.start()
        while microphone.starts < 2 { await Task.yield() }
        try await second.start()
        try await Task { try await router.add(two) { _ in } }.value
        microphone.speak(0.9, at: 0, seconds: 1)
        #expect(microphone.starts == 2, "one microphone serves both meetings")
        clock.value = 1
        await second.stop()
        #expect(microphone.stops == 1, "the first meeting still needs it")
        await first.stop()
        #expect(microphone.stops == 2)
        #expect(try sinks.sink(.microphone, one).level(0.5) == 0.9)
        #expect(try sinks.sink(.microphone, two).level(0.5) == 0)
    }

    @Test func selectingAnotherCallMovesTheMicrophone() async throws {
        let (one, two, microphone) = (UUID(), UUID(), FakeSource())
        let router = MicrophoneRouter(source: microphone)
        let heard = Mutex<[String]>([])
        try await router.add(one) { _ in heard.withLock { $0.append("one") } }
        try await router.add(two) { _ in heard.withLock { $0.append("two") } }
        microphone.speak(1, at: 0, seconds: 0.1)
        await router.select(two)
        microphone.speak(1, at: 0, seconds: 0.1)
        await router.remove(two)
        microphone.speak(1, at: 0, seconds: 0.1)
        #expect(heard.withLock { $0 } == ["one", "two", "one"])
    }
}

extension Mutex where Value == Double {
    /// A clock the test moves.
    final class Box: Sendable {
        private let mutex: Mutex<Double>

        init(_ value: Double) {
            mutex = Mutex(value)
        }

        var value: Double {
            get { mutex.withLock { $0 } }
            set { mutex.withLock { $0 = newValue } }
        }
    }
}
