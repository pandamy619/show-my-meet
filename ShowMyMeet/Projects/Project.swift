import Foundation

/// The colours a project can have. Pink, blue and red are taken: they mean the owner, the others and recording.
enum ProjectColor: String, Sendable, CaseIterable {
    case violet, yellow, green, orange, gray
}

struct Project: Sendable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let color: ProjectColor
    let isInbox: Bool
    /// Bytes the sound of its meetings may take. nil: any number.
    var audioLimit: Int64?
}

/// What to do when a call begins in an app.
enum StartMode: String, Sendable, CaseIterable {
    case automatic
    case ask
    /// Never offer: calls in this app are recorded only when the owner starts it by hand.
    case manual
}

struct RoutingRule: Sendable, Identifiable, Equatable {
    var id: String { bundleID }
    let bundleID: String
    let appName: String
    let projectID: UUID
    let startMode: StartMode
}

/// Where a meeting of an app goes and how its recording starts.
struct Route: Sendable, Equatable {
    /// nil is the inbox.
    let projectID: UUID?
    let startMode: StartMode

    /// - Parameter otherApps: what to do in an app without a rule. Its meetings go to the inbox.
    static func resolve(bundleID: String, rules: [RoutingRule], otherApps: StartMode) -> Route {
        guard let rule = rules.first(where: { $0.bundleID == bundleID }) else {
            return Route(projectID: nil, startMode: otherApps)
        }
        return Route(projectID: rule.projectID, startMode: rule.startMode)
    }
}
