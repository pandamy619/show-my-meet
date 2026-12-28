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
        #expect(phrases.flush(ifSilentAt: 4.3) == [TranscriptPhrase([word("когда", 3, 3.4)])])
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
        // A mark takes no time: the model may set it long after the word.
        #expect(abs((finished.first?.end ?? 0) - 1.24) < 0.0001)
        #expect(words.add("<unk>", at: 2.1).isEmpty)
        // A space of its own completes the word and is none itself.
        #expect(words.add("▁", at: 2.2).map(\.text) == ["Влад"])
        #expect(words.add("да", at: 2.3).isEmpty)
        #expect(words.finish().map(\.text) == ["да"])
        #expect(words.finish().isEmpty)
    }

    @Test func theLastWordDoesNotWaitForTheNextOne() {
        var words = WordAssembler()
        #expect(words.add("▁понял", at: 1).isEmpty)
        #expect(words.finish(ifSilentAt: 1.6).isEmpty)
        #expect(words.finish(ifSilentAt: 1.9).map(\.text) == ["понял"])
        #expect(words.finish(ifSilentAt: 5).isEmpty)
        // A full stop that comes later still ends the phrase, unless a pause has ended it.
        let mark = words.add(".", at: 2)
        #expect(mark == [word(".", 1.08, 1.08)])
        #expect(words.finish().isEmpty)
        var phrases = PhraseBuilder()
        #expect(phrases.add([word("понял", 1, 1.08)]).isEmpty)
        #expect(phrases.add(mark) == [TranscriptPhrase([word("понял.", 1, 1.08)])])
        #expect(phrases.add(mark).isEmpty)
        #expect(phrases.draft == nil)
    }
}
