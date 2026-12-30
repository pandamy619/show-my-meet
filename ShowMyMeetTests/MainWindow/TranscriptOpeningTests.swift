import AppKit
import SwiftUI
import Testing

@testable import ShowMyMeet

/// Where a long transcript is when it is opened.
@MainActor
@Suite(.serialized)
struct TranscriptOpeningTests {
    private let library: TemporaryLibrary
    private let files: RecordingFiles
    private let transcripts: TranscriptionCenter
    private let speakers: SpeakerCenter
    private let id = UUID()

    init() throws {
        library = try TemporaryLibrary()
        files = RecordingFiles(root: library.folder.appending(path: "Meetings"))
        transcripts = TranscriptionCenter(
            recognizer: FakeRecognizer(), store: library.store, files: files,
            wait: { try await Task.sleep(for: .milliseconds(10)) })
        speakers = SpeakerCenter(model: nil, store: library.store, files: files, transcripts: transcripts)
    }

    @Test func aFinishedMeetingOpensAtItsBeginning() async throws {
        let scroll = try await open()
        #expect(await settles { scroll.documentVisibleRect.minY < 1 }, "at \(scroll.documentVisibleRect)")
    }

    @Test func aLinkOpensAFinishedMeetingAtItsLine() async throws {
        let scroll = try await open(at: 1500)
        #expect(
            await settles {
                let place = scroll.documentVisibleRect.midY / height(of: scroll)
                return place > 0.4 && place < 0.6
            }, "at \(scroll.documentVisibleRect) of \(height(of: scroll))")
    }

    @Test func aRunningMeetingOpensAtItsEndAndFollowsTheSpeech() async throws {
        let scroll = try await open(isRunning: true)
        #expect(await settles { isAtEnd(scroll) }, "at \(scroll.documentVisibleRect) of \(height(of: scroll))")
        let count = try #require(transcripts.lines[id]).count
        try files.prepare(id)
        let writer = try TrackFileWriter(at: files.file(.app, of: id))
        for level in [Float(0.1), 0, 0, 0, 0.3, 0, 0, 0] {
            try writer.write([Float](repeating: level, count: 16_000))
        }
        writer.close()
        #expect(await settles { (transcripts.lines[id]?.count ?? 0) > count })
        #expect(await settles { isAtEnd(scroll) }, "at \(scroll.documentVisibleRect) of \(height(of: scroll))")
        transcripts.forget(id)
    }

    /// Opens a transcript of 300 lines, one every ten seconds.
    private func open(isRunning: Bool = false, at line: TimeInterval? = nil) async throws -> NSScrollView {
        let store = library.store
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        let lines = (0..<300).map { index in
            // What a running meeting hears next starts at 0 and comes after them.
            let start = Double(isRunning ? index - 300 : index) * 10
            let text = String(repeating: "Words of line \(index). ", count: index % 7 + 1)
            return TranscriptLine(track: .app, phrase: TranscriptPhrase(start: start, end: start + 5, text: text))
        }
        try await store.addPhrases(lines, to: id)
        if isRunning {
            await transcripts.load(id)
            transcripts.recordingStarted(id)
        } else {
            try await store.setStatus(.completed, of: id, endedAt: .start.addingTimeInterval(3000))
        }
        let meeting = try #require(try await store.meetings().first { $0.id == id })
        let host = NSHostingView(
            rootView: Opened(meeting: meeting, transcripts: transcripts, speakers: speakers, line: line))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.layoutIfNeeded()
        #expect(await settles { (scrollView(in: host)?.documentView?.frame.height ?? 0) > 5000 })
        return try #require(scrollView(in: host))
    }

    private struct Opened: View {
        let meeting: Meeting
        let transcripts: TranscriptionCenter
        let speakers: SpeakerCenter
        @State var line: TimeInterval?

        var body: some View {
            TranscriptView(meeting: meeting, transcripts: transcripts, speakers: speakers, line: $line)
                .frame(width: 800, height: 600)
        }
    }

    private func height(of scroll: NSScrollView) -> CGFloat { scroll.documentView?.frame.height ?? 0 }

    private func isAtEnd(_ scroll: NSScrollView) -> Bool {
        scroll.documentVisibleRect.maxY >= height(of: scroll) - 5
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        view as? NSScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    /// Whether it becomes true soon and stays so.
    private func settles(_ isTrue: () -> Bool) async -> Bool {
        var times = 0
        for _ in 0..<100 where times < 6 {
            try? await Task.sleep(for: .milliseconds(50))
            times = isTrue() ? times + 1 : 0
        }
        return times == 6
    }
}
