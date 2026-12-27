import Foundation

/// Notices calls in any app by one signal: the app holds the microphone and plays sound at the same time.
///
/// Ringing plays sound without the microphone, music and videos never take it, so neither counts.
struct CallDetector {
    enum Event: Equatable {
        /// The signal is there. Recording starts now, so the first words are not lost.
        case began(AudioApp)
        /// It lasted long enough to be a call.
        case confirmed(AudioApp)
        /// It ended before that: a voice message, a sound check.
        case discarded(appID: String)
        case ended(appID: String)
    }

    struct Timing: Equatable {
        /// How long the signal must last to count as a call.
        var confirmation: TimeInterval = 3
        /// How long a call may be completely silent, for example while reconnecting.
        var silence: TimeInterval = 60
        /// How long an app may have no audio process at all, for example while its helper restarts.
        var absence: TimeInterval = 5
        /// How long an app may play sound without the microphone and still be in a call. Some apps give the microphone
        /// back when the owner mutes it, and after a meeting in a browser another tab may keep playing.
        var withoutMicrophone: TimeInterval = 300
    }

    private struct Call {
        let since: Date
        var isConfirmed = false
        var lastSeen: Date
        var lastSound: Date
        var lastMicrophone: Date
    }

    var timing: Timing
    private var calls: [String: Call] = [:]

    init(timing: Timing = Timing()) {
        self.timing = timing
    }

    mutating func update(_ apps: [AudioApp], at now: Date) -> [Event] {
        var events: [Event] = []
        for (id, call) in calls.sorted(by: { $0.key < $1.key }) where !apps.contains(where: { $0.id == id }) {
            if !call.isConfirmed || now.timeIntervalSince(call.lastSeen) >= timing.absence {
                events += end(id)
            }
        }
        for app in apps {
            events += update(app, at: now)
        }
        return events
    }

    private mutating func update(_ app: AudioApp, at now: Date) -> [Event] {
        let inCall = app.usesMicrophone && app.playsSound
        guard var call = calls[app.id] else {
            guard inCall else {
                return []
            }
            calls[app.id] = Call(since: now, lastSeen: now, lastSound: now, lastMicrophone: now)
            return [.began(app)]
        }
        call.lastSeen = now
        if app.usesMicrophone {
            call.lastMicrophone = now
        }
        if app.usesMicrophone || app.playsSound {
            call.lastSound = now
        }
        if !call.isConfirmed {
            guard inCall else {
                return end(app.id)
            }
            if now.timeIntervalSince(call.since) >= timing.confirmation {
                call.isConfirmed = true
                calls[app.id] = call
                return [.confirmed(app)]
            }
        } else if isOver(call, at: now) {
            return end(app.id)
        }
        calls[app.id] = call
        return []
    }

    private func isOver(_ call: Call, at now: Date) -> Bool {
        now.timeIntervalSince(call.lastSound) >= timing.silence
            || now.timeIntervalSince(call.lastMicrophone) >= timing.withoutMicrophone
    }

    private mutating func end(_ id: String) -> [Event] {
        guard let call = calls.removeValue(forKey: id) else {
            return []
        }
        return [call.isConfirmed ? .ended(appID: id) : .discarded(appID: id)]
    }
}
