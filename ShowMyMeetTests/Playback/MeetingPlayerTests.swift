import Foundation
import Synchronization
import Testing

@testable import ShowMyMeet

/// Without a sound: what would be heard is collected instead.
@MainActor
struct MeetingPlayerTests {
    private let library: TemporaryLibrary
    private let files: RecordingFiles
    private let meeting = UUID()

    init() throws {
        library = try TemporaryLibrary()
        files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
        try files.prepare(meeting)
        // Second by second. The call is recorded ten times quieter than the owner.
        for (track, levels) in [(Track.app, [0.02, 0, 0.02, 0.02]), (.microphone, [0, 0.2, 0.2, 0] as [Float])] {
            let writer = try TrackFileWriter(at: files.file(track, of: meeting))
            for level in levels {
                try writer.write([Float](repeating: level, count: 16_000))
            }
            writer.close()
        }
        try files.saveLevels(MeetingLevels(microphone: [0, 0.2, 0.2, 0], app: [0.02, 0, 0.02, 0.02]), of: meeting)
    }

    private func line(_ track: Track, _ start: Double, _ end: Double) -> TranscriptLine {
        TranscriptLine(track: track, phrase: TranscriptPhrase(start: start, end: end, text: ""))
    }

    private func second(_ heard: [Float], _ index: Int) -> Float { heard[index * 16_000 + 8000] }

    @Test func playsBothSidesEquallyLoud() async throws {
        let output = Output()
        let player = MeetingPlayer(files: files) { output }
        var starts = 0
        player.onStart = { starts += 1 }
        #expect(player.canPlay(meeting))
        #expect(!player.canPlay(UUID()))
        player.play(meeting, from: 0, lines: [])
        #expect(player.isPlaying(meeting))
        #expect(starts == 1)
        await player.wait()
        let heard = output.state.withLock { $0.heard }
        #expect(heard.count == 4 * 16_000)
        #expect(abs(second(heard, 0) - 0.08) < 0.001, "the others")
        #expect(abs(second(heard, 1) - 0.08) < 0.001, "the owner")
        #expect(abs(second(heard, 2) - 0.16) < 0.001, "both at once")
        #expect(output.state.withLock { $0.isStopped })
        #expect(player.meeting == nil, "over")
        #expect(player.position == 0)
    }

    @Test func aLineIsHeardAloneWithOnlyItsSide() async throws {
        let output = Output()
        let player = MeetingPlayer(files: files) { output }
        let line = line(.app, 2, 3)
        player.toggle(line, of: meeting)
        #expect(player.line == line.id)
        #expect(!player.isPlaying(meeting), "the meeting's own button does not change")
        await player.wait()
        let heard = output.state.withLock { $0.heard }
        #expect(heard.count == 24_000, "with a quarter of a second around it")
        #expect(abs(heard[12_000] - 0.08) < 0.001)
        #expect(heard[1000] == 0, "the owner speaks here, but is not heard")
        #expect(player.line == nil)
    }

    @Test func showsWhichLineIsSaidAndCanBePaused() async throws {
        let output = Output()
        output.state.withLock { $0.limit = 40_000 }
        let player = MeetingPlayer(files: files) { output }
        let lines = [line(.app, 0, 0.6), line(.microphone, 1.6, 3)]
        player.play(meeting, from: 0, lines: lines)
        while player.spoken != lines[1].id {
            await Task.yield()
        }
        #expect(player.position >= 1.3)
        let place = player.position
        player.pause()
        #expect(!player.isPlaying)
        #expect(player.spoken == nil)
        #expect(player.position == place, "to go on from there")
        while !output.state.withLock({ $0.isStopped }) {
            await Task.yield()
        }

        let next = Output()
        next.state.withLock { $0.limit = 100 }
        let again = MeetingPlayer(files: files) { next }
        again.play(meeting, from: 3.5, lines: lines)
        #expect(again.position == 3.5)
        again.toggle(lines[0], of: meeting)
        #expect(again.line == lines[0].id, "a line takes over from the meeting")
        again.toggle(lines[0], of: meeting)
        #expect(!again.isPlaying, "the second click stops it")
    }

    @Test func aMeetingWithoutSoundIsNoError() async throws {
        let player = MeetingPlayer(files: files) { Output() }
        try files.deleteAudio(of: meeting)
        #expect(!player.canPlay(meeting))
        player.play(meeting, from: 0, lines: [])
        await player.wait()
        #expect(!player.isPlaying)
    }

    @Test func silenceIsNotMadeLoud() {
        #expect(MeetingSound.gain(nil) == 1)
        #expect(MeetingSound.gain([0, 0.0001]) == 1)
        #expect(MeetingSound.gain([0.0005, 0.0005]) == 100)
        #expect(abs(MeetingSound.gain([0.8, 0.8]) - 0.1) < 0.0001)
    }
}

private final class Output: SoundOutput {
    struct State {
        var heard: [Float] = []
        var isStopped = false
        /// Lets no more than this many samples through.
        var limit = Int.max
    }
    let state = Mutex(State())

    func start() throws {}
    func play(_ samples: [Float]) async {
        state.withLock { $0.heard += samples }
        while !Task.isCancelled, state.withLock({ $0.heard.count >= $0.limit }) {
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
    func finish() async {}
    func stop() { state.withLock { $0.isStopped = true } }
}
