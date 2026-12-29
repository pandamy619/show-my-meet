import Foundation

/// A name the owner can give a speaker with one click.
struct Candidate: Equatable, Identifiable {
    var id: String { name.lowercased() }
    let name: String
    let soundsAlike: Bool
    /// In how many meetings of the project.
    let meetings: Int
}

/// Two known voices that sound like one person.
struct Twins: Equatable, Identifiable {
    var id: UUID { one.id }
    let one: KnownVoice
    let other: KnownVoice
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
        let known = peopleToChoose(in: project)
        let others = known.map(\.name).filter { name in !alike.contains { $0.isSameName(as: name) } }
        return (alike + others).filter { !$0.isSameName(as: speaker.name) }.map { name in
            Candidate(
                name: name, soundsAlike: alike.contains(name),
                meetings: known.first { $0.name.isSameName(as: name) }?.meetings ?? 0)
        }
    }

    /// The voices of the project; for the inbox everyone's, as the meeting may belong to any project.
    private func voicesToCompare(in project: UUID?) -> [KnownVoice] {
        project == nil || project == inbox ? voices : voices(of: project)
    }

    /// The people of the project; for the inbox everyone, each once.
    func peopleToChoose(in project: UUID?) -> [Person] {
        guard project == nil || project == inbox else {
            return project.flatMap { people[$0] } ?? []
        }
        return people.values.joined().sorted { ($1.lastMet, $0.name) < ($0.lastMet, $1.name) }
            .reduce(into: []) { found, person in
                if !found.contains(where: { $0.name.isSameName(as: person.name) }) {
                    found.append(person)
                }
            }
    }

    /// The known voice a speaker surely has, when it has another name than the one the owner is giving. Two names for
    /// one voice would keep the app from recognizing it.
    func familiarVoice(of speaker: Speaker, named name: String, project: UUID?) -> KnownVoice? {
        let heardElsewhere = voicesToCompare(in: project).filter { $0.id != speaker.voiceID || $0.meetings > 1 }
        guard let print = speaker.print,
            let closest = heardElsewhere.max(by: {
                $0.closeness(to: print, speaker.evidence) < $1.closeness(to: print, speaker.evidence)
            }), closest.isCertain(speaker), !closest.name.isSameName(as: name)
        else {
            return nil
        }
        return closest
    }

    /// Voices of a project that are most likely one person under two names.
    func twins(in project: UUID) -> [Twins] {
        var left = voices(of: project)
        var twins: [Twins] = []
        while let one = left.popLast() {
            let twin = left.firstIndex { other in
                KnownVoice.closeness(one.print, one.evidence, other.print, other.evidence) >= KnownVoice.certain
            }
            if let twin {
                twins.append(Twins(one: left.remove(at: twin), other: one))
            }
        }
        return twins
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
        let known = voicesToCompare(in: project).map { ($0.name, $0.closeness(to: print, speaker.evidence)) }
        var names: [String] = []
        for (name, closeness) in (named + known).sorted(by: { $0.1 > $1.1 })
        where closeness >= KnownVoice.likely && !names.contains(where: { $0.isSameName(as: name) }) {
            names.append(name)
        }
        return names
    }
}
