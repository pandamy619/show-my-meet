import Foundation
import Testing

@testable import ShowMyMeet

struct RouteTests {
    @Test func aRuleNamesTheProjectAndTheStart() {
        let (work, client) = (UUID(), UUID())
        let rules = [
            RoutingRule(bundleID: "a", appName: "A", projectID: work, startMode: .automatic),
            RoutingRule(bundleID: "b", appName: "B", projectID: client, startMode: .manual),
        ]
        #expect(
            Route.resolve(bundleID: "a", rules: rules, otherApps: .ask) == Route(projectID: work, startMode: .automatic)
        )
        #expect(
            Route.resolve(bundleID: "b", rules: rules, otherApps: .ask) == Route(projectID: client, startMode: .manual))
    }

    @Test func anyOtherAppAsksAndGoesToTheInbox() {
        #expect(
            Route.resolve(bundleID: "ru.mts.link", rules: [], otherApps: .ask) == Route(projectID: nil, startMode: .ask)
        )
    }
}
