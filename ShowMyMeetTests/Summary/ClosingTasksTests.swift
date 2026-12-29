import Foundation
import Testing

@testable import ShowMyMeet

@MainActor
struct ClosingTasksTests {
    @Test func aClosedTaskKeepsItsPlaceForAWhile() async throws {
        let library = try TemporaryLibrary()
        let store = library.store
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        try await store.setStatus(.completed, of: id)
        try await store.saveSummary(
            MeetingSummary(model: "qwen3:14b", madeAt: .start),
            tasks: [MeetingTask(meetingID: id, title: "Прислать отчёт", assignee: .me, start: 0)], of: id)

        // The test ends every while itself.
        let (holds, begun) = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
        var whiles = holds.makeAsyncIterator()
        let defaults = try #require(UserDefaults(suiteName: library.folder.path))
        let center = SummaryCenter(
            store: store, models: ModelChoice(defaults: defaults, memory: 36 << 30),
            hold: { await withCheckedContinuation { _ = begun.yield($0) } })
        await center.loadTasks()
        func task() throws -> MeetingTask { try #require(center.tasks(of: id).first) }

        await center.setStatus(.done, of: try task())
        #expect(try task().status == .done, "crossed out at once")
        #expect(try await store.tasks().first?.status == .done, "and saved")
        #expect(center.placed(try task()).status == .open)
        let first = try #require(await whiles.next())

        // Another click starts the while again, and the end of an earlier one moves nothing.
        await center.setStatus(.open, of: try task())
        let second = try #require(await whiles.next())
        await center.setStatus(.done, of: try task())
        let third = try #require(await whiles.next())
        first.resume()
        second.resume()
        for _ in 0..<20 {
            await Task.yield()
        }
        #expect(center.placed(try task()).status == .open)

        third.resume()
        while !center.held.isEmpty {
            await Task.yield()
        }
        #expect(center.placed(try task()).status == .done)
    }
}
