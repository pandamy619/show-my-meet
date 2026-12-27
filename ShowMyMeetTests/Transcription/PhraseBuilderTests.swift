import Testing

@testable import ShowMyMeet

struct PhraseBuilderTests {
    private func word(_ text: String, _ start: Double, _ end: Double) -> RecognizedWord {
        RecognizedWord(text: text, start: start, end: end)
    }

    @Test func aPhraseEndsWithASentenceOrAPause() {
        var phrases = PhraseBuilder()
        #expect(phrases.add([word("Добрый", 0, 0.4), word("день.", 0.5, 0.9)]).map(\.text) == ["Добрый день."])
        #expect(phrases.draft == nil)
        #expect(phrases.add([word("Влад", 1, 1.4)]).isEmpty)
        #expect(phrases.draft?.text == "Влад")
        #expect(phrases.add([word("когда", 3, 3.4)]).map(\.text) == ["Влад"])
        #expect(phrases.flush(ifSilentAt: 3.5).isEmpty)
        #expect(phrases.flush(ifSilentAt: 4.3) == [TranscriptPhrase(start: 3, end: 3.4, text: "когда")])
        #expect(phrases.flush().isEmpty)
    }

    @Test func aLongPhraseIsSplit() {
        var phrases = PhraseBuilder()
        let words = (0..<100).map { word("слово", Double($0) * 0.5, Double($0) * 0.5 + 0.4) }
        let finished = phrases.add(words) + phrases.flush()
        #expect(finished.count == 3)
        #expect(finished.allSatisfy { $0.end - $0.start <= PhraseBuilder.longest })
        #expect(finished.map(\.text).joined(separator: " ").split(separator: " ").count == 100)
    }

    @Test func piecesBecomeWords() {
        var words = WordAssembler()
        #expect(words.add("▁отч", at: 1).isEmpty)
        #expect(words.add("ет", at: 1.16).isEmpty)
        #expect(words.add(",", at: 1.24).isEmpty)
        let finished = words.add("▁Влад", at: 2)
        #expect(finished.map(\.text) == ["отчет,"])
        #expect(finished.first?.start == 1)
        #expect(abs((finished.first?.end ?? 0) - 1.32) < 0.0001)
        #expect(words.add("<unk>", at: 2.1).isEmpty)
        #expect(words.finish().map(\.text) == ["Влад"])
        #expect(words.finish().isEmpty)
    }
}
