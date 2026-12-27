import Foundation

/// The app a meeting is held in: Zoom, Telegram, a browser, anything with sound.
struct SourceApp: Sendable, Hashable {
    let bundleID: String
    let name: String
}

enum MeetingStatus: String, Sendable {
    /// Being recorded, but not confirmed yet: too short so far, or the owner has not answered.
    case draft
    case recording
    case processing
    case completed
}

struct Meeting: Sendable, Identifiable, Equatable {
    let id: UUID
    let projectID: UUID?
    let title: String
    let app: SourceApp
    let status: MeetingStatus
    let startedAt: Date
    let endedAt: Date?
    let wasInterrupted: Bool
}
