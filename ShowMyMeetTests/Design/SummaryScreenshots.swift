import SwiftUI
import Testing

@testable import ShowMyMeet

extension Screenshots {
    /// Screens 2, 3 (of a project and of all) and 15d.
    func saveSummary(_ on: Screens, project: Project) async throws {
        let (store, summaries) = (on.store, on.summaries)
        let ended = on.library.meetings.filter { $0.status == .completed }
        let (meeting, without) = (try #require(ended.first), try #require(ended.last))
        let olegs = try await store.speakers(of: meeting.id).last
        func day(_ days: Double) -> Date { Calendar.current.startOfDay(for: Date().addingTimeInterval(days * 86_400)) }
        let tasks = [
            MeetingTask(
                meetingID: meeting.id, title: "Выкатить новую версию API на staging", assignee: .me,
                dueText: "сегодня вечером", dueDate: day(0), start: 1940),
            MeetingTask(meetingID: meeting.id, title: "Подготовить отчёт по нагрузке", assignee: .me, start: 1950),
            MeetingTask(
                meetingID: meeting.id, title: "Проверить оплату на staging",
                assignee: olegs.map { .speaker($0.id, name: $0.displayName) } ?? .nobody, dueText: "завтра до обеда",
                dueDate: day(-1), start: 1961),
            MeetingTask(
                meetingID: meeting.id, title: "Описать порядок отката", assignee: .other("Ирина"),
                isAssigneeSure: false, dueText: "на неделе", start: 1969),
        ]
        let summary = MeetingSummary(
            gist: "Личный кабинет готов к запуску, кроме оплаты: её не проверить, пока на staging старая версия API. "
                + "Новая версия выйдет сегодня вечером, проверка завтра до обеда. Запуск 12 января.",
            decisions: [
                .init(text: "Запускаем во вторник, 12 января", start: 1900),
                .init(text: "Оплату проверяем только на новой версии API", start: 1918),
            ], questions: [.init(text: "Кто дежурит в день запуска", start: 1969)], model: "qwen3:14b", madeAt: .start)
        try await store.saveSummary(summary, tasks: tasks, of: meeting.id)
        await summaries.loadTasks()
        await summaries.load(meeting.id)
        await on.speakers.load(meeting.id)
        for (name, page, tab, width) in [
            ("summary", meeting, MeetingPage.Tab.summary, 1000.0), ("summary-narrow", meeting, .summary, 700),
            ("meeting-tasks", meeting, .tasks, 1000), ("summary-none", without, .summary, 1000),
        ] {
            try await save(on.page(page, tab), name, width: width, height: 760)
        }
        for (page, name) in [(MainWindow.Page.tasks(project.id), "tasks"), (.allTasks, "all-tasks")] {
            try await save(
                MainWindow(
                    recorder: on.recorder, transcripts: on.transcripts, speakers: on.speakers, summaries: summaries,
                    player: on.player, library: on.library, page: page), name, width: 1280, height: 820)
        }
        try await save(
            TaskEditor(task: tasks[2], people: TaskPeople(meeting, on.speakers, summaries)) { _ in }
                .background(Color(.Theme.background)), "task-editor", width: 380)
    }
}
