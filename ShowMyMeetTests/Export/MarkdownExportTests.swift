import Foundation
import Testing

@testable import ShowMyMeet

struct MarkdownExportTests {
    private static let oleg = Speaker(id: UUID(), number: 1, name: "Олег")
    private static let meeting = Meeting(
        id: UUID(), projectID: nil, title: "Запуск *кабинета*", app: .telegram, status: .completed, startedAt: .start,
        endedAt: .start.addingTimeInterval(2820), wasInterrupted: false)

    private static func line(_ author: Author, _ start: Double, _ text: String) -> TranscriptLine {
        TranscriptLine(
            track: .app, phrase: TranscriptPhrase(start: start, end: start + 1, text: text), author: author)
    }

    private static func content(summary: MeetingSummary?, tasks: [MeetingTask]) -> MeetingContent {
        MeetingContent(
            meeting: meeting, project: "Заказчик", speakers: [oleg], summary: summary, tasks: tasks,
            lines: [
                line(.me, 0, "Привет"), line(.speaker(oleg.id), 61, "Файл a_b"), line(.speaker(oleg.id), 63, "готов"),
                line(.others, 70, "Да"),
            ])
    }

    @Test func aMeetingHasEverythingInOrder() {
        let summary = MeetingSummary(
            gist: "Speaker 1 чинит.", decisions: [.init(text: "Запускаем во вторник", start: 100)],
            questions: [.init(text: "Кто дежурит", start: 3700)], model: "m", madeAt: .start,
            unnamed: ["Speaker 1": Self.oleg.id])
        let day = Date.start
        let tasks = [
            MeetingTask(meetingID: Self.meeting.id, title: "Написать", assignee: .me, start: 5, status: .done),
            MeetingTask(
                meetingID: Self.meeting.id, title: "Починить", assignee: .speaker(Self.oleg.id, name: "Олег"),
                dueText: "завтра", dueDate: day, start: 9),
            MeetingTask(
                meetingID: Self.meeting.id, title: "Не задача", assignee: .nobody, start: 9, status: .dismissed),
        ]
        let text = MarkdownExport.meeting(Self.content(summary: summary, tasks: tasks))
        let lines = text.components(separatedBy: "\n")
        #expect(lines[0] == #"# Запуск \*кабинета\*"#)
        #expect(lines[2].hasPrefix("Заказчик, Telegram, "))
        #expect(lines[3] == "Олег, Me")
        #expect(text.contains("## Summary\n\nОлег чинит.\n\n## Decisions\n\n- Запускаем во вторник (1:40)\n"))
        #expect(text.contains("## Open questions\n\n- Кто дежурит (1:01:40)\n"))
        let date = day.formatted(date: .long, time: .omitted)
        #expect(
            text.contains(
                "## Tasks\n\n- [ ] **Олег**: Починить — «завтра», \(date) (0:09)\n- [x] **Me**: Написать (0:05)\n"))
        #expect(!text.contains("Не задача"))
        #expect(
            text.hasSuffix(
                "## Transcript\n\n**Me** (0:00): Привет\n\n**Олег** (1:01): Файл a\\_b готов\n\n**Others** (1:10): Да\n"
            ))
    }

    @Test func aMeetingWithoutASummaryHasItsTranscript() {
        let text = MarkdownExport.meeting(Self.content(summary: nil, tasks: []))
        #expect(!text.contains("## Summary"))
        #expect(!text.contains("## Tasks"))
        #expect(text.contains("## Transcript"))
    }

    @Test func tasksNameTheirMeeting() {
        let task = MeetingTask(meetingID: Self.meeting.id, title: "Починить", assignee: .nobody, start: 9)
        let text = MarkdownExport.tasks([task], project: "Работа", titles: [Self.meeting.id: "Созвон"])
        #expect(text == "# Tasks: Работа\n\n- [ ] Починить (Созвон, 0:09)\n")
    }

    @Test func fileNamesHaveNoSlashes() {
        #expect(MarkdownExport.fileName("Созвон 1/2: итоги\n") == "Созвон 1 2 итоги")
        #expect(MarkdownExport.fileName("Созвон", on: .start).hasSuffix("-15 Созвон"))
        #expect(MarkdownExport.fileName(String(repeating: "а", count: 300)).count == 80)
    }

    @Test func theFileHoldsTheText() throws {
        #expect(MarkdownFile.readableContentTypes[0].preferredFilenameExtension == "md")
        #expect(MarkdownFile(name: "a", text: "Текст").text == "Текст")
    }
}
