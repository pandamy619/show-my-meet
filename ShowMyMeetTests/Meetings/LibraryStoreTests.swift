import Foundation
import SwiftData
import Testing

@testable import ShowMyMeet

struct LibraryStoreTests {
    private struct Boom: Error {}
    private let library: TemporaryLibrary
    private var store: LibraryStore { library.store }

    init() throws {
        library = try TemporaryLibrary()
    }

    @Test func inboxIsCreatedOnceAndComesFirst() async throws {
        let first = try await store.inbox(now: .start)
        let second = try await store.inbox(now: .start)
        let work = try await store.createProject(name: " Aaa ", now: .start)
        #expect(first == second)
        #expect(try await store.projects() == [first, work])
        #expect(work.name == "Aaa")
    }

    @Test func projectsSurviveARelaunch() async throws {
        let work = try await store.createProject(name: "Work", now: .start)
        try await store.renameProject(work.id, to: "Job")
        let gone = try await store.createProject(name: "Gone", now: .start)
        try await store.deleteProject(gone.id, now: .start)
        let names = try await library.reopened().projects().map(\.name)
        #expect(names == ["Inbox", "Job"])
    }

    @Test func inboxCannotBeRenamedOrDeleted() async throws {
        let inbox = try await store.inbox(now: .start)
        await #expect(throws: LibraryError.inboxCannotChange) { try await store.renameProject(inbox.id, to: "New") }
        await #expect(throws: LibraryError.inboxCannotChange) { try await store.deleteProject(inbox.id, now: .start) }
        await #expect(throws: LibraryError.emptyName) { try await store.createProject(name: "  ", now: .start) }
    }

    @Test func deletingAProjectKeepsItsMeetingsAndDropsItsRules() async throws {
        let inbox = try await store.inbox(now: .start)
        let work = try await store.createProject(name: "Work", now: .start)
        try await store.setRule(.telegram, projectID: work.id, startMode: .automatic)
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: work.id, now: .start)
        try await store.deleteProject(work.id, now: .start)
        #expect(try await store.meetings().map(\.projectID) == [inbox.id])
        #expect(try await store.rules().isEmpty)
    }

    @Test func aFailureInTheMiddleLeavesThePreviousState() async throws {
        let work = try await store.createProject(name: "Work", now: .start)
        try await store.addDraft(UUID(), app: .telegram, title: "Call", projectID: work.id, now: .start)
        let before = try await store.meetings()
        await #expect(throws: Boom.self) {
            try await store.write { context in
                context.insert(ProjectRecord(id: UUID(), name: "Half", color: .gray, createdAt: .start, isInbox: false))
                for meeting in try context.fetch(FetchDescriptor<MeetingRecord>()) {
                    context.delete(meeting)
                }
                throw Boom()
            }
        }
        // Another change must not bring the failed one back.
        try await store.renameProject(work.id, to: "Job")
        let after = try library.reopened()
        #expect(try await after.projects().map(\.name) == ["Job"])
        #expect(try await after.meetings() == before)
    }

    @Test func newProjectsGetDifferentColours() async throws {
        for name in ["A", "B", "C", "D", "E", "F"] {
            _ = try await store.createProject(name: name, now: .start)
        }
        let projects = try await store.projects()
        #expect(projects.prefix(5).map(\.color) == ProjectColor.allCases)
        #expect(projects.last?.color == .violet)
        let first = try #require(projects.first)
        try await store.setColor(.orange, of: first.id)
        #expect(try await library.reopened().projects().first?.color == .orange)
    }

    @Test func oneRulePerApp() async throws {
        let one = try await store.createProject(name: "One", now: .start)
        let two = try await store.createProject(name: "Two", now: .start)
        try await store.setRule(.telegram, projectID: one.id, startMode: .ask)
        try await store.setRule(.telegram, projectID: two.id, startMode: .automatic)
        #expect(
            try await store.rules() == [
                RoutingRule(
                    bundleID: SourceApp.telegram.bundleID, appName: "Telegram", projectID: two.id, startMode: .automatic
                )
            ])
        try await store.deleteRule(bundleID: SourceApp.telegram.bundleID)
        try await store.deleteRule(bundleID: SourceApp.telegram.bundleID)
        #expect(try await store.rules().isEmpty)
    }

    @Test func aMeetingOfADeletedProjectGoesToTheInbox() async throws {
        try await store.addDraft(UUID(), app: .link, title: "Call", projectID: UUID(), now: .start)
        let inbox = try await store.inbox(now: .start)
        #expect(try await store.meetings().first?.projectID == inbox.id)
    }

    @Test func unfinishedMeetingsAreKeptAndMarkedAfterACrash() async throws {
        let (draft, live, done) = (UUID(), UUID(), UUID())
        for id in [draft, live, done] {
            try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        }
        try await store.setStatus(.recording, of: live)
        try await store.setStatus(.completed, of: done, endedAt: .start.addingTimeInterval(60))
        let relaunched = try library.reopened()
        #expect(try await relaunched.closeInterrupted() == 2)
        let meetings = try await relaunched.meetings()
        #expect(meetings.count == 3)
        #expect(meetings.allSatisfy { $0.status == .completed })
        #expect(Set(meetings.filter(\.wasInterrupted).map(\.id)) == [draft, live])
        #expect(try await relaunched.closeInterrupted() == 0)
    }

    @Test func meetingsMoveRenameAndDelete() async throws {
        let work = try await store.createProject(name: "Work", now: .start)
        let id = UUID()
        try await store.addDraft(id, app: .telegram, title: "Call", projectID: nil, now: .start)
        try await store.moveMeeting(id, to: work.id)
        try await store.renameMeeting(id, to: "Plan")
        #expect(try await store.meetings().map(\.title) == ["Plan"])
        #expect(try await store.meetings().map(\.projectID) == [work.id])
        try await store.deleteMeeting(id)
        await #expect(throws: LibraryError.meetingNotFound) { try await store.deleteMeeting(id) }
    }
}
