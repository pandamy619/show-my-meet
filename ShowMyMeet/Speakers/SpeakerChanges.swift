import Foundation

/// What the owner changes about speakers and voices after a meeting.
extension SpeakerCenter {
    func name(_ speaker: Speaker, _ name: String, remembersVoice: Bool, in meeting: UUID) async {
        await change(meeting) {
            try await self.store.nameSpeaker(speaker.id, name, remembersVoice: remembersVoice)
        }
    }

    func removeName(of speaker: Speaker, in meeting: UUID) async {
        await change(meeting) { try await self.store.removeName(of: speaker.id) }
    }

    /// With everything they said.
    func delete(_ speaker: Speaker, in meeting: UUID) async {
        await change(meeting) { try await self.store.deleteSpeaker(speaker.id) }
    }

    func merge(_ speaker: Speaker, into other: Speaker, in meeting: UUID) async {
        await change(meeting) { try await self.store.mergeSpeaker(speaker.id, into: other.id) }
    }

    func setAuthor(_ author: Author, of line: TranscriptLine, in meeting: UUID) async {
        await change(meeting) { try await self.store.setAuthor(author, of: line.id) }
    }

    func setNewAuthor(_ name: String, of line: TranscriptLine, in meeting: UUID) async {
        await change(meeting) { try await self.store.setNewAuthor(name, of: line.id) }
    }

    /// Everywhere. A voice of the project that has the name already becomes one with it.
    func rename(_ voice: KnownVoice, to name: String) async {
        await change(nil) { try await self.store.renameVoice(voice.id, to: name) }
    }

    func delete(_ voice: KnownVoice) async {
        await change(nil) { try await self.store.deleteVoice(voice.id) }
    }

    func deleteVoices(of project: UUID) async {
        await change(nil) { try await self.store.deleteVoices(of: project) }
    }
}
