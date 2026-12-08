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
        let pct = HubBallSubscriptionPolicy.savingsPercent(monthlyPrice: Decimal(string: "1.99")!, yearlyPrice: Decimal(string: "12.99")!)
        #expect(pct == 46)
        #expect(HubBallSubscriptionPolicy.savingsPercent(monthlyPrice: 2, yearlyPrice: 24) == nil)
        #expect(HubBallSubscriptionPolicy.savingsPercent(monthlyPrice: 0, yearlyPrice: 10) == nil)
    }

    @Test func freeVsProGatingRulesMatchProductPolicy() throws {
        // Free allows Home, Games, Standings, Team Stats; gates News, Social, Fantasy
        #expect(!HubBallSubscriptionPolicy.isPageProOnly(.today))
        #expect(!HubBallSubscriptionPolicy.isPageProOnly(.games))
        #expect(!HubBallSubscriptionPolicy.isPageProOnly(.standings))
        #expect(!HubBallSubscriptionPolicy.isPageProOnly(.stats))
        #expect(HubBallSubscriptionPolicy.isPageProOnly(.news))
        #expect(HubBallSubscriptionPolicy.isPageProOnly(.social))
        #expect(HubBallSubscriptionPolicy.isPageProOnly(.fantasy))

        // Free restricts stats scope to Team (0) only; Pro unlocks Conference (1) & League (2)
        #expect(HubBallSubscriptionPolicy.canAccessStatsScope(0, isPro: false))
        #expect(!HubBallSubscriptionPolicy.canAccessStatsScope(1, isPro: false))
        #expect(!HubBallSubscriptionPolicy.canAccessStatsScope(2, isPro: false))
        #expect(HubBallSubscriptionPolicy.canAccessStatsScope(1, isPro: true))
        #expect(HubBallSubscriptionPolicy.canAccessStatsScope(2, isPro: true))

        // Free locks other 3 leagues and other teams; Pro unlocks all
        #expect(HubBallSubscriptionPolicy.canAccessLeague(.nba, activeLeague: .nba, isPro: false))
        #expect(!HubBallSubscriptionPolicy.canAccessLeague(.nfl, activeLeague: .nba, isPro: false))
        #expect(HubBallSubscriptionPolicy.canAccessLeague(.nfl, activeLeague: .nba, isPro: true))

        #expect(HubBallSubscriptionPolicy.canAccessTeam(sport: .nba, teamID: "2", activeSport: .nba, activeTeamID: "2", isPro: false))
        #expect(!HubBallSubscriptionPolicy.canAccessTeam(sport: .nba, teamID: "14", activeSport: .nba, activeTeamID: "2", isPro: false))
        #expect(!HubBallSubscriptionPolicy.canAccessTeam(sport: .nfl, teamID: "17", activeSport: .nba, activeTeamID: "2", isPro: false))
        #expect(HubBallSubscriptionPolicy.canAccessTeam(sport: .nfl, teamID: "17", activeSport: .nba, activeTeamID: "2", isPro: true))

        // My Teams caps to 1 active team on Free without discarding saved favorites on Pro
        let celtics = try #require(LabSport.nba.team("2"))
        let patriots = try #require(LabSport.nfl.team("17"))
        let bruins = try #require(LabSport.nhl.team("1"))
        let freeTeams = HubBallSubscriptionPolicy.allowedMyTeams(from: [bruins, celtics, patriots], activeSport: .nba, activeTeamID: "2", isPro: false)
        #expect(freeTeams.map(LabFavorites.key) == [LabFavorites.key(celtics)])
        let proTeams = HubBallSubscriptionPolicy.allowedMyTeams(from: [bruins, celtics, patriots], activeSport: .nba, activeTeamID: "2", isPro: true)
        #expect(proTeams.count == 3)
    }

    @Test @MainActor func socialModerationHidesPostsAndMutesAuthors() throws {
        let suite = "SocialModerationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let moderation = HubBallSocialModeration(defaults: defaults)
        let p1 = NBASocialPost(id: "cid-1", teamID: "2", text: "Go Celtics", author: "Beat Writer", url: URL(string: "https://bsky.app/profile/writer.bsky.social/post/1")!, published: .now, likes: 5, handle: "writer.bsky.social")
        let p2 = NBASocialPost(id: "cid-2", teamID: "2", text: "Spam post", author: "Troll", url: URL(string: "https://bsky.app/profile/troll.bsky.social/post/2")!, published: .now, likes: 0, handle: "troll.bsky.social")
        #expect(moderation.isVisible(p1))
        #expect(moderation.isVisible(p2))

        moderation.hidePost("cid-1", defaults: defaults)
        #expect(!moderation.isVisible(p1))
        #expect(moderation.isVisible(p2))

        moderation.muteAuthor("TROLL.bsky.social", defaults: defaults)
        #expect(!moderation.isVisible(p2))
        #expect(moderation.moderatedCount == 2)

        moderation.clearAll(defaults: defaults)
        #expect(moderation.isVisible(p1))
        #expect(moderation.isVisible(p2))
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
