import Foundation
import Testing
@testable import Hub_Ball

#if HUB_TESTFLIGHT_X_FEEDS
@Suite struct PreviewFeedAcceptanceTests {
    // Opt in when qualifying a new TestFlight build. Reads published JSON only.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUB_VERIFY_LIVE_SOCIAL"] == "1"))
    @MainActor func everyTeamLoadsPublishedPosts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var checked = 0
        for sport in LabSport.allCases {
            for team in sport.teams {
                let session = NBASession(team: team, newsCacheDirectory: directory)
                let label = "\(sport.key) \(team.abbreviation)"
                try #require(session.jobs("social") == ["social", "scoreboard"], "\(label) has no scheduled feed")
                let origin = try #require(HubStatsConfiguration.origin)
                let url = try NBASocialSnapshotProvider.feedURL(team: team)
                #expect(url == origin.appending(path: "x/data/\(sport.key)/\(team.abbreviation)/x-feed.json"))
                let loaded = await session.load("social", force: true)
                try #require(loaded, "\(label) failed to load its published feed")
                let feed = try #require(session.social.value)
                let rows = feed.posts(mode: .recent, team: team.id)
                #expect(rows.contains { !$0.text.isEmpty && !$0.author.isEmpty }, "\(label) has no readable cards")
                checked += 1
            }
        }
        #expect(checked == 124)
        print("Verified live X cards for \(checked) teams using app sessions.")
    }
}
#endif
