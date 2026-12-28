import AVFoundation
import Testing

@testable import ShowMyMeet

struct AppVolumeTests {
    /// Interleaved sound: every frame has these values, one for each channel.
    private func sound(_ frame: [Float], frames: Int) throws -> AVAudioPCMBuffer {
        let layout = try #require(
            AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(frame.count)))
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: 48_000, interleaved: true, channelLayout: layout)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = try #require(buffer.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self))
        for index in 0..<(frames * frame.count) {
            samples[index] = frame[index % frame.count]
        }
        return buffer
    }

    private func frame(_ index: Int, of buffer: AVAudioPCMBuffer) -> [Float] {
        let channels = Int(buffer.format.channelCount)
        guard let samples = buffer.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else {
            return []
        }
        return (0..<channels).map { samples[index * channels + $0] }
    }

    private func isClose(_ one: [Float], _ two: [Float]) -> Bool {
        one.count == two.count && zip(one, two).allSatisfy { abs($0 - $1) < 0.001 }
    }

    @Test func theVolumeGlidesAndEveryChannelStaysInPlace() throws {
        // As the monitor with six channels, of which an app uses two.
        let input = try sound([0.8, -0.4, 0, 0, 0, 0], frames: 4800)
        let output = try sound([9, 9, 9, 9, 9, 9], frames: 4800)
        let fader = Fader(goal: 0.25, sampleRate: 48_000)
        fader.play(input.audioBufferList, to: output.mutableAudioBufferList)
        #expect(frame(0, of: output)[0] > 0.79, "no click at the start")
        #expect(isClose(frame(4799, of: output), [0.2, -0.1, 0, 0, 0, 0]))
        // The next piece goes on where this one ended.
        fader.goal = 0
        fader.play(input.audioBufferList, to: output.mutableAudioBufferList)
        #expect(isClose([frame(0, of: output)[0]], [0.2]))
        #expect(isClose(frame(4799, of: output), [0, 0, 0, 0, 0, 0]))
    }

    @Test func whatDoesNotFitIsSilentAndNotNoise() throws {
        let fader = Fader(goal: 1, sampleRate: 48_000)
        let short = try sound([0.5, 0.5], frames: 100)
        let output = try sound([9, 9], frames: 200)
        fader.play(short.audioBufferList, to: output.mutableAudioBufferList)
        #expect(isClose(frame(99, of: output), [0.5, 0.5]))
        #expect(frame(100, of: output) == [0, 0])
        let mono = try sound([0.5], frames: 200)
        fader.play(mono.audioBufferList, to: output.mutableAudioBufferList)
        #expect(frame(0, of: output) == [0, 0])
    }

    @Test func theSliderIsEvenForTheEar() {
        #expect(AppVolume.gain(0) == 0)
        #expect(AppVolume.gain(0.5) == 0.25)
        #expect(AppVolume.gain(1) == 1)
        #expect(AppVolume.gain(7) == 1)
        #expect(AppVolume.gain(-1) == 0)
    }

    @Test func anAppWithoutSoundWaitsAndStops() async throws {
        // No such process: there is no device to turn down yet, and that is no failure.
        let volume = AppVolume(processes: [UInt32.max])
        try await volume.set(0.3)
        await volume.follow([UInt32.max - 1])
        await volume.stop()
    }
}
