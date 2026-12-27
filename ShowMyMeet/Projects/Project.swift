import Foundation

struct Project: Sendable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let isInbox: Bool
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
    let projectID: UUID
    let startMode: StartMode
}

/// Where a meeting of an app goes and how its recording starts.
struct Route: Sendable, Equatable {
    /// nil is the inbox.
    let projectID: UUID?
    let startMode: StartMode

    /// An app without a rule: ask, and keep the meeting in the inbox until the owner chooses.
    static let unknownApp = Route(projectID: nil, startMode: .ask)

    static func resolve(bundleID: String, rules: [RoutingRule]) -> Route {
        guard let rule = rules.first(where: { $0.bundleID == bundleID }) else {
            return .unknownApp
        }
        return Route(projectID: rule.projectID, startMode: rule.startMode)
    }
}
