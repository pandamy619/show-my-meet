import CoreAudio
import Foundation
import Synchronization

/// How loud the owner hears one app. The recording is not affected.
protocol AppVolumeControlling: Sendable {
    /// - Parameter volume: from 0 to 1, evenly for the ear. At 1 the app plays by itself again.
    func set(_ volume: Float) async throws
    /// Follows the app to its present processes and the devices they play to.
    func follow(_ processes: [UInt32]) async
    func stop() async
}

/// macOS has no volume per app. So this mutes what the app plays and plays it again, quieter, to the same device. At
/// full volume it does nothing at all.
///
/// The mute belongs to the tap: when the tap goes, also because this app crashed, macOS lets the app sound again.
actor AppVolume: AppVolumeControlling {
    private var processes: [UInt32]
    private var volume: Float = 1
    private var mixers: [String: DeviceMixer] = [:]
    /// Devices that did not work. Tried again when the slider or the processes change, not twice a second.
    private var failed: Set<String> = []

    init(processes: [UInt32]) {
        self.processes = processes
    }

    func set(_ volume: Float) throws {
        self.volume = volume
        failed = []
        try update()
    }

    func follow(_ processes: [UInt32]) {
        // A helper may have quit since the list was read, and one dead process spoils the whole tap.
        let alive = processes.filter {
            CoreAudioObject.value(kAudioProcessPropertyPID, of: $0, initial: pid_t(0)) != nil
        }
        guard !alive.isEmpty else {
            return
        }
        if alive != self.processes {
            failed = []
        }
        self.processes = alive
        do {
            try update()
        } catch {
            AppLogger.capture.error("Cannot keep the volume: \(String(describing: error), privacy: .public)")
        }
    }

    func stop() {
        volume = 1
        removeMixers { _ in true }
    }

    private func update() throws {
        guard volume < 1 else {
            removeMixers { _ in true }
            return
        }
        let devices = Self.devices(of: processes)
        // An app that is silent for a moment has no device. Its mixer waits.
        if !devices.isEmpty {
            removeMixers { !devices.keys.contains($0) }
        }
        for (uid, device) in devices where !failed.contains(uid) {
            if let mixer = mixers[uid], mixer.follow(processes) {
                mixer.gain = Self.gain(volume)
                continue
            }
            removeMixers { $0 == uid }
            do {
                mixers[uid] = try DeviceMixer(
                    processes: processes, device: device, uid: uid, gain: Self.gain(volume))
            } catch {
                failed.insert(uid)
                throw error
            }
        }
    }

    private func removeMixers(where isUnneeded: (String) -> Bool) {
        for uid in mixers.keys.filter(isUnneeded) {
            mixers.removeValue(forKey: uid)?.stop()
        }
    }

    /// The ear hears loudness about by its logarithm: the square comes close enough for a slider.
    static func gain(_ volume: Float) -> Float {
        let volume = min(max(volume, 0), 1)
        return volume * volume
    }

    /// The devices the processes play to now, by their UID.
    private static func devices(of processes: [UInt32]) -> [String: AudioObjectID] {
        var found: [String: AudioObjectID] = [:]
        for process in processes
        where CoreAudioObject.value(kAudioProcessPropertyIsRunningOutput, of: process, initial: UInt32(0)) == 1 {
            let devices = CoreAudioObject.objects(
                kAudioProcessPropertyDevices, of: process, scope: kAudioObjectPropertyScopeOutput)
            for device in devices {
                if let uid = CoreAudioObject.string(kAudioDevicePropertyDeviceUID, of: device) {
                    found[uid] = device
                }
            }
        }
        return found
    }
}

/// Plays what an app sends to one device again with another volume.
private final class DeviceMixer {
    private let device: AudioObjectID
    private let taps: [(tap: AudioObjectID, description: CATapDescription)]
    private let sampleRate: Double
    private let fader: Fader
    private var processes: [UInt32]
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?

    var gain: Float {
        get { fader.goal }
        set { fader.goal = newValue }
    }

    /// One tap for each stream of the device, in the stream's own format: a mixdown would lose channels.
    init(processes: [UInt32], device: AudioObjectID, uid: String, gain: Float) throws {
        self.device = device
        self.processes = processes
        sampleRate = Self.sampleRate(of: device)
        fader = Fader(goal: gain, sampleRate: sampleRate)
        let streams = CoreAudioObject.objects(
            kAudioDevicePropertyStreams, of: device, scope: kAudioObjectPropertyScopeOutput)
        var taps: [(tap: AudioObjectID, description: CATapDescription)] = []
        do {
            for index in streams.indices {
                taps.append(try Self.tap(processes, uid: uid, stream: index))
            }
        } catch {
            taps.forEach { AudioHardwareDestroyProcessTap($0.tap) }
            throw error
        }
        self.taps = taps
        do {
            try start(uid)
        } catch {
            stop()
            throw error
        }
    }

    /// - Returns: false when the device has changed so much that a new mixer is needed.
    func follow(_ processes: [UInt32]) -> Bool {
        guard Self.sampleRate(of: device) == sampleRate else {
            return false
        }
        guard processes != self.processes else {
            return true
        }
        self.processes = processes
        return taps.allSatisfy { tap, description in
            description.__processes = processes.map { NSNumber(value: $0) }
            return CoreAudioObject.update(tap, with: description)
        }
    }

    func stop() {
        if let ioProc {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        ioProc = nil
        if aggregate != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregate)
        }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        taps.forEach { AudioHardwareDestroyProcessTap($0.tap) }
    }

    private static func sampleRate(of device: AudioObjectID) -> Double {
        CoreAudioObject.value(kAudioDevicePropertyNominalSampleRate, of: device, initial: 0.0) ?? 0
    }

    private static func tap(
        _ processes: [UInt32], uid: String, stream: Int
    ) throws -> (tap: AudioObjectID, description: CATapDescription) {
        let description = CATapDescription(
            __processes: processes.map { NSNumber(value: $0) }, andDeviceUID: uid, withStream: stream)
        description.name = "Show My Meet"
        description.isPrivate = true
        // Only while the mixer runs: if it does not start, the app is heard as before.
        description.muteBehavior = .mutedWhenTapped
        var tap = AudioObjectID(kAudioObjectUnknown)
        try CoreAudioError.check(AudioHardwareCreateProcessTap(description, &tap), "Creating the volume tap")
        let format = CoreAudioObject.value(kAudioTapPropertyFormat, of: tap, initial: AudioStreamBasicDescription())
        guard let format, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
            AudioHardwareDestroyProcessTap(tap)
            throw CoreAudioError(operation: "Reading the volume tap", status: kAudioHardwareUnsupportedOperationError)
        }
        return (tap, description)
    }

    private func start(_ uid: String) throws {
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Show My Meet Volume",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            // Without the inputs: opening the microphone of a headset would change its sound.
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: uid, kAudioSubDeviceInputChannelsKey: 0] as [String: Any]
            ],
            kAudioAggregateDeviceTapListKey: taps.map { tap in
                [
                    kAudioSubTapUIDKey: tap.description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ] as [String: Any]
            },
        ]
        try CoreAudioError.check(
            AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate), "Creating the volume device")
        let fader = fader
        let status = AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, nil) { _, input, _, output, _ in
            fader.play(input, to: output)
        }
        try CoreAudioError.check(status, "Creating the volume callback")
        try CoreAudioError.check(AudioDeviceStart(aggregate, ioProc), "Starting the volume device")
    }
}

/// Copies sound with a volume that glides to its goal, so nothing clicks. Runs on the audio thread: no locks, no
/// memory allocation.
final class Fader: Sendable {
    private static let glide = 0.01

    private let goalBits: Atomic<UInt32>
    private let currentBits: Atomic<UInt32>
    private let step: Float

    var goal: Float {
        get { Float(bitPattern: goalBits.load(ordering: .relaxed)) }
        set { goalBits.store(newValue.bitPattern, ordering: .relaxed) }
    }

    /// Starts at full volume: that is what the owner hears at that moment.
    init(goal: Float, sampleRate: Double) {
        goalBits = Atomic(goal.bitPattern)
        currentBits = Atomic(Float(1).bitPattern)
        step = Float(1 - exp(-1 / (Self.glide * max(sampleRate, 8000))))
    }

    /// Both lists have one buffer for each stream of the device, interleaved. Other inputs come before the taps.
    func play(_ input: UnsafePointer<AudioBufferList>, to output: UnsafeMutablePointer<AudioBufferList>) {
        let sources = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let targets = UnsafeMutableAudioBufferListPointer(output)
        let goal = goal
        let start = Float(bitPattern: currentBits.load(ordering: .relaxed))
        var end = start
        let extra = sources.count - targets.count
        for index in targets.indices {
            let target = targets[index]
            guard let to = target.mData?.assumingMemoryBound(to: Float.self) else {
                continue
            }
            let (wide, samples) = (Int(target.mNumberChannels), Int(target.mDataByteSize) / MemoryLayout<Float>.size)
            guard extra + index >= 0, let from = sources[extra + index].mData?.assumingMemoryBound(to: Float.self),
                sources[extra + index].mNumberChannels == target.mNumberChannels, wide > 0
            else {
                to.update(repeating: 0, count: samples)
                continue
            }
            let heard = min(Int(sources[extra + index].mDataByteSize) / MemoryLayout<Float>.size, samples)
            var gain = start
            for frame in 0..<(heard / wide) {
                gain += (goal - gain) * step
                for channel in 0..<wide {
                    to[frame * wide + channel] = from[frame * wide + channel] * gain
                }
            }
            if heard < samples {
                (to + heard).update(repeating: 0, count: samples - heard)
            }
            end = gain
        }
        currentBits.store(end.bitPattern, ordering: .relaxed)
    }
}
