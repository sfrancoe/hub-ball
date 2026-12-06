import Foundation
import Testing
@testable import Hub_Ball

@Suite("My Teams multi-sport dashboard")
struct MyTeamsTests {
    @Test func prioritySortingOrdersLiveBeforeTodayBeforeUpcomingBeforeIdle() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-06T18:00:00Z")!
        let calendar = Calendar(identifier: .gregorian)
        let celtics = try #require(LabSport.nba.team("2"))
        let patriots = try #require(LabSport.nfl.team("17"))
        let bruins = try #require(LabSport.nhl.team("1"))
        let redSox = try #require(LabSport.mlb.team("2"))

        func makeGame(id: String, date: Date, state: String) -> NBAGame {
            let side = NBASide(teamID: "1", abbreviation: "A", name: "Team A", score: 10, quarters: [])
            let opp = NBASide(teamID: "2", abbreviation: "B", name: "Team B", score: 8, quarters: [])
            return NBAGame(id: id, date: date, home: side, away: opp, state: state,
                           status: state == "in" ? "Q3 4:22" : "", completed: state == "post", venue: "", broadcast: "CBS")
        }

        let livePatriots = MyTeamsSorting.rank(
            team: patriots,
            featuredGame: makeGame(id: "g1", date: now.addingTimeInterval(-1800), state: "in"),
            isLive: true, now: now, calendar: calendar
        )
        let todayCeltics = MyTeamsSorting.rank(
            team: celtics,
            featuredGame: makeGame(id: "g2", date: now.addingTimeInterval(3600), state: "pre"),
            isLive: false, now: now, calendar: calendar
        )
        let tomorrowBruins = MyTeamsSorting.rank(
            team: bruins,
            featuredGame: makeGame(id: "g3", date: now.addingTimeInterval(86_400), state: "pre"),
            isLive: false, now: now, calendar: calendar
        )
        let offseasonRedSox = MyTeamsSorting.rank(
            team: redSox, featuredGame: nil, isLive: false, now: now, calendar: calendar
        )

        #expect(livePatriots.bucket < todayCeltics.bucket)
        #expect(todayCeltics.bucket < tomorrowBruins.bucket)
        #expect(tomorrowBruins.bucket < offseasonRedSox.bucket)
    }

    @Test func resolvesStarredFavoritesOrFallsBackToOneTeamPerLeague() throws {
        let suite = "MyTeamsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Empty favorites -> 4 default/active teams (one per sport)
        let fallback = MyTeamsSorting.resolveTeams(favoritesRaw: "", defaults: defaults)
        #expect(fallback.count == 4)
        #expect(fallback.map(\.sport) == LabSport.leagueBarOrder)

        // Explicit starred favorites across 3 sports
        let celtics = try #require(LabSport.nba.team("2"))
        let patriots = try #require(LabSport.nfl.team("17"))
        let bruins = try #require(LabSport.nhl.team("1"))
        let stored = [celtics, patriots, bruins].map(LabFavorites.key).joined(separator: ",")
        let resolved = MyTeamsSorting.resolveTeams(favoritesRaw: stored, defaults: defaults)
        #expect(resolved.map(LabFavorites.key) == [LabFavorites.key(bruins), LabFavorites.key(celtics), LabFavorites.key(patriots)])
    }

    @Test func widgetSnapshotBridgeRoundTripsTeamsCleanly() throws {
        let now = Date(timeIntervalSince1970: 1_796_580_000)
        let item = MyTeamWidgetItem(
            key: "nfl:17", sport: "NFL", teamID: "17", teamName: "New England Patriots",
            abbreviation: "NE", primaryHex: "#002244", alternateHex: "#C60C30",
            record: "6–5", rankLabel: "#7 AFC", isLive: true, statusLabel: "Q3 8:14",
            opponentAbbr: "BUF", opponentName: "Buffalo Bills", isHome: true,
            teamScore: 21, opponentScore: 17, gameDate: now, broadcast: "CBS",
            lastResultLabel: "W 35–10 vs LAC", lastResultWon: true, updatedAt: now
        )
        let snapshot = MyTeamsWidgetSnapshot(generatedAt: now, teams: [item])
        MyTeamsSnapshotBridge.save(snapshot)
        let loaded = try #require(MyTeamsSnapshotBridge.load())
        #expect(loaded.teams.count == 1)
        #expect(loaded.teams.first == item)
    }
}
