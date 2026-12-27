import AVFoundation
import Foundation

enum MicrophoneError: Error {
    case notAllowed
    case noDevice
}

/// The default microphone. Follows the system when the owner changes the input device.
actor Microphone: AudioSource {
    private var engine: AVAudioEngine?
    private var changes: Task<Void, Never>?
    private var deliver: (@Sendable (AudioChunk) -> Void)?

    func start(_ deliver: @escaping @Sendable (AudioChunk) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw MicrophoneError.notAllowed
        }
        self.deliver = deliver
        try startEngine()
    }

    func stop() {
        stopEngine()
        deliver = nil
    }

    private func startEngine() throws {
        guard let deliver else {
            return
        }
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw MicrophoneError.noDevice
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable buffer, time in
            if let chunk = AudioChunk(buffer, time: HostClock.seconds(time.hostTime)) {
                deliver(chunk)
            }
        }
        try engine.start()
        self.engine = engine
        let notifications = NotificationCenter.default.notifications(
            named: .AVAudioEngineConfigurationChange, object: engine
        ).map { _ in }
        changes = Task { [weak self] in
            for await _ in notifications {
                await self?.restart()
            }
        }
    }

    private func stopEngine() {
        changes?.cancel()
        changes = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func restart() {
        guard deliver != nil else {
            return
        }
        stopEngine()
        do {
            try startEngine()
            AppLogger.capture.info("Restarted the microphone after a device change")
        } catch {
            AppLogger.capture.error("Cannot restart the microphone: \(String(describing: error), privacy: .public)")
        }
    }
}
