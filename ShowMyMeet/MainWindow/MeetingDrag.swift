import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist.
    static let meeting = UTType(exportedAs: "com.pandamy619.ShowMyMeet.meeting")
}

/// A meeting on its way to another project. Only its number travels, nothing of what was said.
struct MeetingDrag: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .meeting).visibility(.ownProcess)
    }
}

extension LibraryModel {
    /// Moves the dropped meetings that are not in the project yet.
    func drop(_ items: [MeetingDrag], on project: UUID) async {
        for meeting in meetings where meeting.projectID != project && items.contains(where: { $0.id == meeting.id }) {
            await move(meeting, to: project)
        }
    }
}
