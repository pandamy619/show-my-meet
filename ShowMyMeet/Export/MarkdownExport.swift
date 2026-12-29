import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Meetings and tasks as Markdown, for notes and trackers. Headings are in the language of the app.
enum MarkdownExport {
    /// Everything of one meeting: the summary, the tasks and the transcript.
    static func meeting(_ content: MeetingContent, calendar: Calendar = .current) -> String {
        let meeting = content.meeting
        var parts = ["# \(escaped(meeting.title))", head(content, calendar)]
        if let summary = content.summary?.named(content.speakers) {
            let heading = String(localized: "Summary")
            if !summary.gist.isEmpty {
                parts.append("## \(heading)\n\n\(escaped(summary.gist))")
            }
            parts += [
                points(String(localized: "Decisions"), summary.decisions),
                points(String(localized: "Open questions"), summary.questions),
            ].compactMap(\.self)
        }
        let tasks = content.tasks.filter { $0.status != .dismissed }.sorted(by: MeetingTask.order)
        if !tasks.isEmpty {
            let list = tasks.map { task($0, from: MeetingClock.text($0.start)) }.joined(separator: "\n")
            parts.append("## \(String(localized: "Tasks"))\n\n\(list)")
        }
        let transcript = transcript(content)
        if !transcript.isEmpty {
            parts.append("## \(String(localized: "Transcript"))\n\n\(transcript)")
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// Tasks of several meetings, as the list on screen has them.
    static func tasks(_ tasks: [MeetingTask], project: String, titles: [UUID: String]) -> String {
        let list = tasks.map { item in
            let place = [titles[item.meetingID].map(escaped), MeetingClock.text(item.start)].compactMap(\.self)
            return task(item, from: place.joined(separator: ", "))
        }
        return "# \(String(localized: "Tasks")): \(escaped(project))\n\n\(list.joined(separator: "\n"))\n"
    }

    /// A name for the file. Slashes and colons cannot be in one.
    static func fileName(_ title: String, on day: Date? = nil) -> String {
        let bare = title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
            .joined(separator: " ").split(separator: " ").joined(separator: " ")
        let date = day.map { $0.formatted(.iso8601.year().month().day().dateSeparator(.dash)) }
        return [date, String(bare.prefix(80))].compactMap(\.self).joined(separator: " ")
    }

    private static func head(_ content: MeetingContent, _ calendar: Calendar) -> String {
        let meeting = content.meeting
        let start = meeting.startedAt.formatted(date: .long, time: .shortened)
        let end = meeting.endedAt.map { "–\($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        let place = [content.project, meeting.app.name].filter { !$0.isEmpty }.map(escaped)
        let speakers = content.speakers.map { escaped($0.displayName) }
        let people = speakers.isEmpty ? nil : (speakers + [String(localized: "Me")]).joined(separator: ", ")
        return [(place + [start + end]).joined(separator: ", "), people].compactMap(\.self).joined(separator: "  \n")
    }

    private static func points(_ title: String, _ points: [MeetingSummary.Point]) -> String? {
        points.isEmpty
            ? nil
            : "## \(title)\n\n"
                + points.map { "- \(escaped($0.text)) (\(MeetingClock.text($0.start)))" }.joined(separator: "\n")
    }

    private static func task(_ task: MeetingTask, from place: String) -> String {
        let who = task.assignee == .nobody ? "" : "**\(escaped(task.assignee.shown))**: "
        let said = task.dueText.map { "«\(escaped($0))»" }
        let date = task.dueDate?.formatted(date: .long, time: .omitted)
        let due = [said, date].compactMap(\.self).joined(separator: ", ")
        let box = task.status == .open ? "[ ]" : "[x]"
        return "- \(box) \(who)\(escaped(task.title))\(due.isEmpty ? "" : " — \(due)") (\(place))"
    }

    /// Lines of one person in a row are one paragraph.
    private static func transcript(_ content: MeetingContent) -> String {
        let names = Dictionary(uniqueKeysWithValues: content.speakers.map { ($0.id, $0.displayName) })
        var paragraphs: [(author: Author, text: String)] = []
        for line in content.lines {
            let text = escaped(line.phrase.text)
            if let last = paragraphs.last, last.author == line.author {
                paragraphs[paragraphs.count - 1].text += " \(text)"
                continue
            }
            let name =
                switch line.author {
                case .me: String(localized: "Me")
                case .others: String(localized: "Others")
                case .speaker(let id): names[id] ?? String(localized: "Others")
                }
            let time = MeetingClock.text(line.phrase.start)
            paragraphs.append((line.author, "**\(escaped(name))** (\(time)): \(text)"))
        }
        return paragraphs.map(\.text).joined(separator: "\n\n")
    }

    /// What people said must not turn into formatting.
    private static func escaped(_ text: String) -> String {
        var result = ""
        for character in text.split(whereSeparator: \.isNewline).joined(separator: " ") {
            if "\\`*_[]<>#|~".contains(character) {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }
}

/// What an exported meeting is made of.
struct MeetingContent {
    let meeting: Meeting
    let project: String
    let speakers: [Speaker]
    let summary: MeetingSummary?
    let tasks: [MeetingTask]
    let lines: [TranscriptLine]
}

/// A text on its way to where the owner wants it.
struct MarkdownFile: FileDocument {
    static let readableContentTypes = [UTType("net.daringfireball.markdown") ?? .plainText]

    let name: String
    let text: String

    init(name: String, text: String) {
        self.name = name
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        name = configuration.file.filename ?? ""
        text = configuration.file.regularFileContents.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

extension View {
    /// Asks where to save a text and saves it there.
    func exportsMarkdown(_ file: Binding<MarkdownFile?>, _ library: LibraryModel) -> some View {
        fileExporter(
            isPresented: Binding(get: { file.wrappedValue != nil }, set: { if !$0 { file.wrappedValue = nil } }),
            document: file.wrappedValue, contentType: MarkdownFile.readableContentTypes[0],
            defaultFilename: file.wrappedValue?.name
        ) { result in
            if case .failure(let error) = result {
                library.fail(error)
            }
        }
    }
}
