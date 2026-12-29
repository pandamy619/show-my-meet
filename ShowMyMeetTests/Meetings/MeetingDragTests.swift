import Foundation
import Testing

@testable import ShowMyMeet

@MainActor
struct MeetingDragTests {
    @Test func aDroppedMeetingMovesToTheProject() async throws {
        let temporary = try TemporaryLibrary()
        let store = temporary.store
        let library = LibraryModel(
            store: store, files: RecordingFiles(root: temporary.folder.appending(path: "Meetings")))
        let project = try await store.createProject(name: "Work", now: .start)
        let (dragged, other) = (UUID(), UUID())
        for id in [dragged, other] {
            try await store.addDraft(id, app: .link, title: "Call", projectID: nil, now: .start)
        }
        await library.reload()

        await library.drop([MeetingDrag(id: dragged), MeetingDrag(id: UUID())], on: project.id)

        #expect(library.meetings(in: project.id).map(\.id) == [dragged])
        #expect(library.meetings.first { $0.id == other }?.projectID == library.inboxID)
        #expect(!library.hasFailed)
    }
}
