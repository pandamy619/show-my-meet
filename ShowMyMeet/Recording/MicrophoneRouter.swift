import Foundation
import Synchronization

/// Shares the one microphone between meetings. The owner speaks in one call at a time: only the selected meeting hears
/// the microphone, the others get silence (`TrackWriter` fills the gap).
actor MicrophoneRouter {
    typealias Listener = @Sendable (AudioChunk) -> Void

    private struct Listeners {
        var byMeeting: [UUID: Listener] = [:]
        var selected: UUID?
    }

    private let source: any AudioSource
    /// Read on the audio queue, so it is not part of the actor.
    private let listeners = Mutex(Listeners())
    private var isRunning = false

    init(source: any AudioSource) {
        self.source = source
    }

    /// Adds a meeting. The first one also gets the microphone; a later one gets it when it is selected.
    func add(_ meeting: UUID, listener: @escaping Listener) async throws {
        listeners.withLock {
            $0.byMeeting[meeting] = listener
            $0.selected = $0.selected ?? meeting
        }
        guard !isRunning else {
            return
        }
        isRunning = true
        do {
            try await source.start { [weak self] chunk in
                self?.deliver(chunk)
            }
        } catch {
            isRunning = false
            throw error
        }
        // The last meeting may have ended while the owner was answering the permission request.
        if listeners.withLock({ $0.byMeeting.isEmpty }) {
            await stopSource()
        }
    }

    func remove(_ meeting: UUID) async {
        let isEmpty = listeners.withLock {
            $0.byMeeting[meeting] = nil
            if $0.selected == meeting {
                $0.selected = $0.byMeeting.count == 1 ? $0.byMeeting.keys.first : nil
            }
            return $0.byMeeting.isEmpty
        }
        if isEmpty, isRunning {
            await stopSource()
        }
    }

    func select(_ meeting: UUID) {
        listeners.withLock {
            if $0.byMeeting[meeting] != nil {
                $0.selected = meeting
            }
        }
    }

    private func stopSource() async {
        isRunning = false
        await source.stop()
    }

    private nonisolated func deliver(_ chunk: AudioChunk) {
        let listener = listeners.withLock { state in
            state.selected.flatMap { state.byMeeting[$0] }
        }
        listener?(chunk)
    }
}
