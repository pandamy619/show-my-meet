import Foundation
import Testing

@testable import ShowMyMeet

struct WordSearchTests {
    private func found(_ typed: String, in text: String) -> [String] {
        WordSearch(typed)?.ranges(in: text).map { String(text[$0]) } ?? []
    }

    @Test(arguments: [
        ("нагрузка", "Отчёт по нагрузке"), ("отчет", "Где отчёт?"), ("ОТЧЁТЫ", "нет отчётов"),
        ("звонок", "после звонка"),
        ("материалы", "нет материала"), ("проверить", "я проверил"), ("проверим", "надо проверить"),
        ("запускаемся", "запускаем"), ("новая", "о новой версии"), ("releases", "the next release"),
        ("нагр", "нагрузка"),
        ("v2", "выкатили v2"),
    ])
    func aWordIsFoundInAnyForm(typed: String, text: String) {
        #expect(found(typed, in: text).count == 1)
    }

    @Test(arguments: [
        ("канал", "канул"), ("план", "платье"), ("рузка", "нагрузка"), ("стол", "сто"), ("я", "я"), (" ?", "Да?"),
        ("", ""),
    ])
    func anotherWordIsNot(typed: String, text: String) {
        #expect(found(typed, in: text).isEmpty)
    }

    @Test func allWordsHaveToBeThere() {
        let text = "По оплате: оплату проверим завтра"
        #expect(found("завтра оплата", in: text) == ["оплате", "оплату", "завтра"])
        #expect(found("оплата вчера", in: text).isEmpty)
    }

    @Test func theFoundWordsStandOut() throws {
        let marked = try #require(WordSearch("отчёт")).marked("Пришлю отчёты 👍 завтра")
        let runs = marked.runs.filter { $0.backgroundColor != nil }.map { String(marked[$0.range].characters) }
        #expect(runs == ["отчёты"])
        #expect(String(marked.characters) == "Пришлю отчёты 👍 завтра")
    }

    @Test func stepsGoAroundTheEnds() {
        let ids = (0..<3).map { _ in UUID() }
        var found = FoundLines()
        found.step(by: 1)
        #expect(found.current == nil)
        found.update(ids, for: WordSearch("ab"))
        #expect(found.place == 1)
        found.step(by: -1)
        #expect(found.place == 3)
        found.step(by: 1)
        #expect(found.place == 1)
    }

    @Test func theFirstLineIsShownOnceTheTranscriptIsLoaded() {
        let id = UUID()
        var found = FoundLines()
        found.update([], for: WordSearch("ab"))
        found.update([id], for: WordSearch("ab"))
        #expect(found.current == id)
    }

    @Test func aCallThatGoesOnDoesNotMoveTheSearch() {
        let ids = (0..<4).map { _ in UUID() }
        var found = FoundLines()
        found.update(Array(ids[0..<2]), for: WordSearch("ab"))
        found.step(by: 1)
        found.update(ids, for: WordSearch("ab"))
        #expect(found.current == ids[1])
        // The owner went to a line of a task.
        found.current = nil
        found.update(ids, for: WordSearch("ab"))
        #expect(found.current == nil)
        found.update([ids[2]], for: WordSearch("abc"))
        #expect(found.current == ids[2])
        found.update([], for: nil)
        #expect(found.current == nil)
    }
}
