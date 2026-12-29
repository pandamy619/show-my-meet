import Foundation

/// What a meeting came to.
struct MeetingSummary: Codable, Sendable, Equatable {
    /// A decision or a question left open.
    struct Point: Codable, Sendable, Hashable {
        var text: String
        /// Where in the meeting it was said, in seconds.
        let start: TimeInterval
    }

    var gist = ""
    var decisions: [Point] = []
    var questions: [Point] = []
    /// The language model that made it.
    let model: String
    let madeAt: Date
    /// Speakers who had no name yet, by what the text calls them. It follows when they get one.
    var unnamed: [String: UUID] = [:]

    /// With the names speakers have by now.
    func named(_ speakers: [Speaker]) -> MeetingSummary {
        var result = self
        for (old, id) in unnamed {
            guard let name = speakers.first(where: { $0.id == id })?.name, !name.isEmpty else {
                continue
            }
            // `Speaker 1` is also the beginning of `Speaker 12`.
            let pattern = NSRegularExpression.escapedPattern(for: old) + "(?![0-9])"
            func replace(_ text: String) -> String {
                text.replacingOccurrences(
                    of: pattern, with: NSRegularExpression.escapedTemplate(for: name), options: .regularExpression)
            }
            result.gist = replace(result.gist)
            for index in result.decisions.indices {
                result.decisions[index].text = replace(result.decisions[index].text)
            }
            for index in result.questions.indices {
                result.questions[index].text = replace(result.questions[index].text)
            }
        }
        return result
    }
}

enum TaskStatus: String, Sendable {
    case open, done
    /// The owner said it is no task.
    case dismissed
}

/// Who does a task.
enum Assignee: Sendable, Hashable {
    case me
    case speaker(UUID, name: String)
    /// Someone who did not speak in the meeting.
    case other(String)
    case nobody

    /// Empty for the owner and for nobody.
    var name: String {
        switch self {
        case .me, .nobody: ""
        case .speaker(_, let name), .other(let name): name
        }
    }

    /// Whether it is the same person as in another meeting.
    func isSame(as other: Assignee) -> Bool {
        self == .me || other == .me || self == .nobody || other == .nobody
            ? self == other : name.isSameName(as: other.name)
    }
}

/// Something to do after a meeting.
struct MeetingTask: Sendable, Identifiable, Equatable {
    var id = UUID()
    let meetingID: UUID
    var title: String
    var assignee: Assignee
    /// Whether whoever it is said so themselves.
    var isAssigneeSure = true
    /// As it was said.
    var dueText: String?
    var dueDate: Date?
    /// Where in the meeting it was said, in seconds.
    let start: TimeInterval
    var status = TaskStatus.open
    /// The owner changed it, so a new summary leaves it alone.
    var isEdited = false

    func isOverdue(_ now: Date) -> Bool {
        status == .open && dueDate.map { $0 < Calendar.current.startOfDay(for: now) } ?? false
    }

    /// With a date first, the earliest at the top; then in the order they were said.
    static func order(_ one: MeetingTask, _ two: MeetingTask) -> Bool {
        switch (one.dueDate, two.dueDate) {
        case (let first?, let second?) where first != second: first < second
        case (_?, nil): true
        case (nil, _?): false
        default: one.start < two.start
        }
    }
}
