import AVFoundation
import CoreAudio
import Foundation

/// Records the sound of one app with a Core Audio process tap, without other apps and without changing what the owner
/// hears.
///
/// - The tap is mono: on an output device with more than two channels a stereo tap loses a channel.
/// - The private aggregate device holds only the tap, no output device, so changing headphones does not stop it.
actor ProcessTap: AppAudioSource {
    private struct Running {
        let tap: AudioObjectID
        let device: AudioObjectID
        let ioProc: AudioDeviceIOProcID
        let description: CATapDescription
        let sampleRate: Double
    }

    private let queue = DispatchQueue(label: "com.pandamy619.ShowMyMeet.tap", qos: .userInitiated)
    private var processes: [UInt32]
    private var running: Running?
    private var deliver: (@Sendable (AudioChunk) -> Void)?

    init(processes: [UInt32]) {
        self.processes = processes
    }

    func start(_ deliver: @escaping @Sendable (AudioChunk) -> Void) throws {
        self.deliver = deliver
        try startTap()
    }

    func stop() {
        stopTap()
        deliver = nil
    }

    /// Points the running tap at the app's present processes, and starts it anew when its format has changed (AirPods
    /// switch to another sample rate when the microphone comes on).
    func follow(_ processes: [UInt32]) {
        guard deliver != nil, !processes.isEmpty else {
            return
        }
        let changed = processes != self.processes
        self.processes = processes
        if let running, let format = Self.format(of: running.tap), format.mSampleRate == running.sampleRate {
            guard changed else {
                return
            }
            if update(running) {
                return
            }
        }
        stopTap()
        do {
            try startTap()
            AppLogger.capture.info("Restarted the tap of an app")
        } catch {
            AppLogger.capture.error("Cannot restart the tap: \(String(describing: error), privacy: .public)")
        }
    }

    private func update(_ running: Running) -> Bool {
        running.description.__processes = processes.map { NSNumber(value: $0) }
        var address = CoreAudioObject.address(kAudioTapPropertyDescription)
        var description = running.description
        let status = withUnsafeMutablePointer(to: &description) {
            AudioObjectSetPropertyData(
                running.tap, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), $0)
        }
        return status == noErr
    }

    private static func format(of tap: AudioObjectID) -> AudioStreamBasicDescription? {
        CoreAudioObject.value(kAudioTapPropertyFormat, of: tap, initial: AudioStreamBasicDescription())
    }

    private func startTap() throws {
        let description = CATapDescription(monoMixdownOfProcesses: processes)
        description.name = "Show My Meet"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        try CoreAudioError.check(AudioHardwareCreateProcessTap(description, &tap), "Creating the tap")
        var device = AudioObjectID(kAudioObjectUnknown)
        do {
            guard var stream = Self.format(of: tap), let format = AVAudioFormat(streamDescription: &stream) else {
                throw CoreAudioError(operation: "Reading the tap format", status: kAudioHardwareUnspecifiedError)
            }
            let settings = Self.aggregate(of: description)
            try CoreAudioError.check(
                AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "Creating the device")
            let ioProc = try startDevice(device, format: format)
            running = Running(
                tap: tap, device: device, ioProc: ioProc, description: description, sampleRate: stream.mSampleRate)
        } catch {
            if device != kAudioObjectUnknown {
                AudioHardwareDestroyAggregateDevice(device)
            }
            AudioHardwareDestroyProcessTap(tap)
            throw error
        }
    }

    private static func aggregate(of description: CATapDescription) -> [String: Any] {
        [
            kAudioAggregateDeviceNameKey: "Show My Meet",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ] as [String: Any]
            ],
        ]
    }

    private func startDevice(_ device: AudioObjectID, format: AVAudioFormat) throws -> AudioDeviceIOProcID {
        let deliver = deliver
        var created: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&created, device, queue) { _, input, inputTime, _, _ in
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil),
                let chunk = AudioChunk(buffer, time: HostClock.seconds(inputTime.pointee.mHostTime))
            else {
                return
            }
            deliver?(chunk)
        }
        try CoreAudioError.check(status, "Creating the audio callback")
        guard let created else {
            throw CoreAudioError(operation: "Creating the audio callback", status: kAudioHardwareUnspecifiedError)
        }
        let started = AudioDeviceStart(device, created)
        if started != noErr {
            AudioDeviceDestroyIOProcID(device, created)
        }
        try CoreAudioError.check(started, "Starting the device")
        return created
    }

    private func stopTap() {
        guard let running else {
            return
        }
        self.running = nil
        AudioDeviceStop(running.device, running.ioProc)
        AudioDeviceDestroyIOProcID(running.device, running.ioProc)
        AudioHardwareDestroyAggregateDevice(running.device)
        AudioHardwareDestroyProcessTap(running.tap)
    }
}
