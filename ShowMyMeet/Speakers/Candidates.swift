import Foundation

/// A name the owner can give a speaker with one click.
struct Candidate: Equatable, Identifiable {
    var id: String { name.lowercased() }
    let name: String
    let soundsAlike: Bool
    /// In how many meetings of the project.
    let meetings: Int
}

/// Whom a speaker may be.
extension SpeakerCenter {
    /// Whom a speaker without a name sounds like: a named speaker of the meeting or a voice of its project. Only a
    /// suggestion, the owner decides.
    func suggestion(for speaker: Speaker, in meeting: UUID, project: UUID?) -> String? {
        speaker.name.isEmpty ? soundsLike(speaker, in: meeting, project: project).first : nil
    }

    /// The people of the project to choose a name from: first whom the speaker sounds like, then the ones met last.
    func candidates(for speaker: Speaker, in meeting: UUID, project: UUID?) -> [Candidate] {
        let alike = soundsLike(speaker, in: meeting, project: project)
        let known = project.flatMap { people[$0] } ?? []
        let others = known.map(\.name).filter { name in !alike.contains { $0.isSameName(as: name) } }
        return (alike + others).filter { !$0.isSameName(as: speaker.name) }.map { name in
            Candidate(
                name: name, soundsAlike: alike.contains(name),
                meetings: known.first { $0.name.isSameName(as: name) }?.meetings ?? 0)
        }
    }

    /// Whether the project knows someone of this name with quite another voice.
    func soundsUnlike(_ name: String, _ speaker: Speaker, project: UUID?) -> Bool {
        voices(of: project).first { $0.name.isSameName(as: name) }.map { voice in
            voice.id != speaker.voiceID && voice.isUnlike(speaker)
        } ?? false
    }

    /// Names, the most likely first.
    private func soundsLike(_ speaker: Speaker, in meeting: UUID, project: UUID?) -> [String] {
        guard let print = speaker.print else {
            return []
        }
        let named = (speakers[meeting] ?? []).filter { !$0.name.isEmpty && $0.id != speaker.id }.compactMap { other in
            other.print.map { (other.name, KnownVoice.closeness($0, other.evidence, print, speaker.evidence)) }
        }
        let known = voices(of: project).map { ($0.name, $0.closeness(to: print, speaker.evidence)) }
        var names: [String] = []
        for (name, closeness) in (named + known).sorted(by: { $0.1 > $1.1 })
        where closeness >= KnownVoice.likely && !names.contains(where: { $0.isSameName(as: name) }) {
            names.append(name)
        }
        return names
    }
}
