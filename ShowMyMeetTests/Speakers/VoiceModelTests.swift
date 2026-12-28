import Foundation
import Testing

@testable import ShowMyMeet

/// The real voice models in the real app bundle, inside the sandbox. Skipped where the app was built without them.
@Suite(.enabled(if: VoiceModel(bundle: .main) != nil))
struct VoiceModelTests {
    @Test(.timeLimit(.minutes(2)))
    func twoVoicesAreToldApartAndRecognized() async throws {
        let model = try #require(VoiceModel(bundle: .main))
        async let her = SyntheticVoice.speak("Добрый день, коллеги. Давайте начнём с релиза, потом обсудим отчёт.")
        async let him = SyntheticVoice.speak(
            "Good morning everyone, the release is ready and the report comes tomorrow.", language: "en-GB")
        let (one, two) = try await (her, him)
        let sound = one + two + one + two
        var diarizer = Diarizer(model: model)
        try await diarizer.advance(isComplete: true) { from, count in Array(sound.dropFirst(from).prefix(count)) }
        let heard = diarizer.result()
        try #require(heard.prints.count == 2)
        var start = 0.0
        for (index, part) in [one, two, one, two].enumerated() {
            let end = start + Double(part.count) / TrackWriter.sampleRate
            #expect(heard.speaker(from: start, to: end) == index % 2)
            start = end
        }
        let (first, second) = (heard.evidence[0], heard.evidence[1])
        #expect(KnownVoice.closeness(heard.prints[0], first, heard.prints[1], second) < KnownVoice.likely)

        var again = Diarizer(model: model)
        try await again.advance(isComplete: true) { from, count in Array(two.dropFirst(from).prefix(count)) }
        let voice = try #require(again.result().prints.first)
        let evidence = again.result().evidence[0]
        #expect(KnownVoice.closeness(voice, evidence, heard.prints[1], second) > KnownVoice.certain)
    }
}
