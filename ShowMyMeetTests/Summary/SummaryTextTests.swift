import Foundation
import Testing

@testable import ShowMyMeet

struct SummaryTextTests {
    private static func line(_ author: Author, _ start: Double, _ text: String, seconds: Double = 2) -> TranscriptLine {
        TranscriptLine(
            track: .app, phrase: TranscriptPhrase(start: start, end: start + seconds, text: text), author: author)
    }

    private let oleg = UUID()

    private func text(_ lines: [TranscriptLine]) -> SummaryText {
        SummaryText(lines) { $0.author == .speaker(oleg) ? "Олег" : "Собеседники" }
    }

    @Test func joinsWhatOnePersonSaysInARow() {
        let read = text([
            Self.line(.me, 0, "Привет"), Self.line(.speaker(oleg), 3, "Да, вчера"),
            Self.line(.speaker(oleg), 6, "на стабильность гонял"), Self.line(.me, 7, "Угу."),
            Self.line(.speaker(oleg), 9, "в общем"), Self.line(.speaker(oleg), 60, "И ещё"),
            Self.line(.others, 70, "Кто здесь?"),
        ])
        #expect(read.remarks.map(\.author) == ["Я", "Олег", "Олег", "Собеседники"])
        #expect(read.remarks[1].text == "Да, вчера на стабильность гонял в общем")
        #expect(read.remarks[1].start == 3)
        #expect(read.remarks[1].end == 11)
        #expect(read.authors == ["Я", "Олег", "Собеседники"])
        #expect(read.text(0..<2) == "1. Я: Привет\n2. Олег: Да, вчера на стабильность гонял в общем")
        #expect(read.text([0], owner: "Владелец") == "1. Владелец: Привет")
    }

    @Test func dividesALongMeetingWithoutLosingARemark() {
        let long = String(repeating: "слово ", count: 40)
        let read = text((0..<100).map { Self.line($0 % 2 == 0 ? .me : .speaker(oleg), Double($0) * 20, long) })
        let parts = read.parts(letters: 6000, overlap: 4)
        #expect(parts.count > 3)
        #expect(parts.first?.lowerBound == 0)
        #expect(parts.last?.upperBound == 100)
        for (one, two) in zip(parts, parts.dropFirst()) {
            #expect(two.lowerBound == one.upperBound - 4)
        }
        for part in parts {
            #expect(part.count >= 10, "no part is a mere rest")
            #expect(read.remarks[part].reduce(0) { $0 + $1.text.count } <= 6000 * 3 / 2)
        }
        #expect(read.parts(letters: 100_000, overlap: 4) == [0..<100])
        #expect(text([]).parts(letters: 100, overlap: 4).isEmpty)
    }

    @Test func findsWordsInOtherForms() {
        #expect("Создать скрипт для проверки слоёв".isAlike("Создание скрипта, проверка слоев"))
        #expect(!"Создать скрипт".isAlike("Завершить работу над кнопками"))
        #expect("починить авторизацию.".asSentence == "Починить авторизацию")
    }
}

struct DueDateTests {
    /// A Tuesday.
    private static let day = DateComponents(year: 2026, month: 12, day: 29, hour: 9, minute: 30)

    @Test(arguments: [
        ("сегодня вечером", 12, 29), ("завтра до обеда", 12, 30), ("послезавтра", 12, 31), ("к среде", 12, 30),
        ("во вторник", 1, 5), ("до конца недели", 1, 1), ("к пятнице", 1, 1), ("за два дня", 12, 31),
        ("через неделю", 1, 5), ("через 3 дня", 1, 1), ("12 января", 1, 12), ("до 15-го", 1, 15), ("30 числа", 12, 30),
        ("до конца месяца", 12, 31), ("до конца года", 12, 31), ("tomorrow", 12, 30), ("by Friday", 1, 1),
        ("к концу дня", 12, 29),
    ])
    func countsFromTheDayOfTheMeeting(_ text: String, _ month: Int, _ day: Int) throws {
        let calendar = Calendar(identifier: .gregorian)
        let meeting = try #require(calendar.date(from: Self.day))
        let date = try #require(DueDate.date(text, from: meeting, calendar: calendar), "\(text)")
        #expect(calendar.component(.month, from: date) == month)
        #expect(calendar.component(.day, from: date) == day)
        #expect(calendar.component(.hour, from: date) == 0)
        #expect(date >= calendar.startOfDay(for: meeting))
    }

    @Test(arguments: [
        ("Передать проект команде к февралю", "к февралю"),
        ("Закончить отчёт до конца недели и отдать", "до конца недели"),
        ("Прислать план к 15 января", "к 15 января"), ("Send the plan by Friday", "by Friday"),
        ("Подготовить демо к концу марта", "к концу марта"), ("К среде собрать данные", "К среде"),
    ])
    func findsATimeWithinATask(_ task: String, _ time: String) {
        #expect(DueDate.phrase(in: task) == time)
    }

    @Test(arguments: [
        "Подключиться к средству проверки", "Довести до среднего качества", "Перенести встречу на завтра",
        "Перейти к маркетингу", "Посмотреть план на февраль", "Доехать до июньской площади", "Go by maypole",
    ])
    func takesNoOtherWordsForATime(_ task: String) {
        #expect(DueDate.phrase(in: task) == nil)
    }

    @Test(arguments: ["на неделе", "потом", "после обсуждения с Олегом", "как можно скорее", "7 задач", "в марте"])
    func doesNotGuess(_ text: String) throws {
        let calendar = Calendar(identifier: .gregorian)
        let meeting = try #require(calendar.date(from: Self.day))
        #expect(DueDate.date(text, from: meeting, calendar: calendar) == nil)
    }
}
