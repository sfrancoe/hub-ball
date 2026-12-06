import Foundation
import Testing
@testable import Hub_Ball

struct HubBallSubscriptionTests {
    @Test func tierIsFreeWhenNoActiveProducts() {
        #expect(HubBallSubscriptionPolicy.tier(activeProductIDs: []) == .free)
        #expect(HubBallSubscriptionPolicy.tier(activeProductIDs: ["com.other.product"]) == .free)
    }

    @Test func tierIsProForMonthlyOrYearlyProduct() {
        #expect(HubBallSubscriptionPolicy.tier(activeProductIDs: [HubBallProductID.monthly.rawValue]) == .pro)
        #expect(HubBallSubscriptionPolicy.tier(activeProductIDs: [HubBallProductID.yearly.rawValue]) == .pro)
    }

    @Test func savingsPercentMatchesMonthlyVsAnnualPricing() {
        let pct = HubBallSubscriptionPolicy.savingsPercent(monthlyPrice: Decimal(string: "2.99")!, yearlyPrice: Decimal(string: "19.99")!)
        #expect(pct == 44)
        #expect(HubBallSubscriptionPolicy.savingsPercent(monthlyPrice: 2, yearlyPrice: 24) == nil)
        #expect(HubBallSubscriptionPolicy.savingsPercent(monthlyPrice: 0, yearlyPrice: 10) == nil)
    }

    @Test func deepLinkParsesMyTeamsAndValidTeams() throws {
        #expect(HubBallDeepLink.parse(HubBallDeepLink.myTeamsURL) == .myTeams)
        #expect(HubBallDeepLink.parse(try #require(URL(string: "hubball://my-teams"))) == .myTeams)

        let celticsURL = HubBallDeepLink.teamURL(sport: .nba, teamID: "2")
        #expect(HubBallDeepLink.parse(celticsURL) == .team(sport: .nba, teamID: "2"))

        let patriotsURL = try #require(URL(string: "hubball://team/nfl/17"))
        #expect(HubBallDeepLink.parse(patriotsURL) == .team(sport: .nfl, teamID: "17"))

        let bruinsURL = try #require(URL(string: "hubball://team/nhl/1"))
        #expect(HubBallDeepLink.parse(bruinsURL) == .team(sport: .nhl, teamID: "1"))

        let redSoxURL = try #require(URL(string: "hubball://team/mlb/3"))
        #expect(HubBallDeepLink.parse(redSoxURL) == .team(sport: .mlb, teamID: "3"))
    }

    @Test func deepLinkRejectsInvalidSchemesSportsAndTeams() throws {
        #expect(HubBallDeepLink.parse(try #require(URL(string: "https://hubball.app/team/nba/2"))) == nil)
        #expect(HubBallDeepLink.parse(try #require(URL(string: "hubball://team/soccer/1"))) == nil)
        #expect(HubBallDeepLink.parse(try #require(URL(string: "hubball://team/nba/99999"))) == nil)
        #expect(HubBallDeepLink.parse(try #require(URL(string: "hubball://unknown"))) == nil)
    }

    @Test func storeKitConfigurationDefinesMonthlyAndYearlyProducts() throws {
        // Locate repo's HubBall.storekit next to the Xcode project during local test runs if available.
        let envPath = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // HubBallTests
            .deletingLastPathComponent() // ios/Hub Ball
            .appendingPathComponent("HubBall.storekit")
        guard FileManager.default.fileExists(atPath: envPath.path) else { return }
        let data = try Data(contentsOf: envPath)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let groups = try #require(json?["subscriptionGroups"] as? [[String: Any]])
        let subs = groups.flatMap { $0["subscriptions"] as? [[String: Any]] ?? [] }
        let productIDs = Set(subs.compactMap { $0["productID"] as? String })
        #expect(productIDs.contains(HubBallProductID.monthly.rawValue))
        #expect(productIDs.contains(HubBallProductID.yearly.rawValue))
    }
}
