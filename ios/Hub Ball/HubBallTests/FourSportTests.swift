import Foundation
import Testing
import UIKit
@testable import Hub_Ball

@Suite(.serialized) struct FourSportTests {
    private func fixture(_ name: String) throws -> NBAJSON {
        let url = try #require(Bundle(for: FourSportFixtureToken.self).url(forResource: name, withExtension: "json"))
        return try NBAParse.json(Data(contentsOf: url))
    }
    @Test func favoritesKeepSportsSeparateAndHaveNoSingleTeamLimit() throws {
        var stored = ""
        for sport in LabSport.allCases {
            for team in sport.teams { stored = LabFavorites.toggled(team, stored: stored) }
        }
        #expect(stored.split(separator: ",").count == 124)
        let boston = LabSport.nba.defaultTeam
        stored = LabFavorites.toggled(boston, stored: stored)
        #expect(!LabFavorites.contains(boston, stored: stored))
        #expect(LabFavorites.contains(LabSport.mlb.defaultTeam, stored: stored))
        let sorted = LabFavorites.sorted(LabSport.nba.teams, stored: stored)
        #expect(sorted.last?.id == boston.id)
        #expect(sorted.dropLast().map(\.fullName) == sorted.dropLast().map(\.fullName).sorted())
    }
    @Test func completeIndependentRegistries() {
        for sport in [LabSport.nfl, .nhl] {
            #expect(sport.teams.count == 32)
            #expect(Set(sport.teams.map(\.id)).count == 32)
            #expect(sport.teams.allSatisfy { $0.sport == sport })
            for conference in sport.conferences { #expect(sport.teams.filter { $0.conference == conference }.count == 16) }
        }
        #expect(LabSport.nfl.defaultTeam.fullName == "New England Patriots")
        #expect(LabSport.nhl.defaultTeam.fullName == "Boston Bruins")
        #expect(LabSport.nhl.teams.contains { $0.fullName == "Utah Mammoth" })
        #expect(LabSport.nba.team("1") != LabSport.nhl.team("1"))
        #expect(LabSport.nba.teams.count == 30)
        #if HUB_NBA_PROTOTYPE || HUB_FOUR_SPORTS
        let teams = LabSport.allCases.flatMap(\.teams)
        #expect(Set(teams.map(\.logoAssetName)).count == 124)
        for team in teams {
            #expect(UIImage(named: team.logoAssetName) != nil, "Missing logo for \(team.sport.rawValue) \(team.fullName)")
        }
        #endif
    }
    @Test func baseballMapsEveryExistingTeamAndUsesRegularSeasonTotals() throws {
        #expect(LabSport.mlb.teams.count == 30)
        #expect(Set(LabSport.mlb.teams.compactMap(\.hubTeamID)) == Set(HubTeam.allCases.map(\.id)))
        #expect(LabSport.mlb.defaultTeam.fullName == "Boston Red Sox")
        #expect(LabSport.mlb.teams.first { $0.hubTeamID == "athletics" }?.fullName == "Athletics")
        #expect(LabSport.mlb.allLeaderCategories.count == MLBPlayerStat.allCases.count)
        #expect(MLBPlayerGroup.batting.columns.contains(.homeRuns))
        #expect(LabSport.mlb.periodLabel(9, status: "Final/10") == "10")
        #expect(LabSport.nhl.periodLabel(4, status: "Final/2OT") == "OT2")
        #expect(LabSport.nhl.periodLabel(4, status: "Final/SO") == "SO")
    }
    @Test func standingsPreserveSportRules() throws {
        for sport in [LabSport.nfl, .nhl] {
            let rows = try NBAParse.standings(fixture("\(sport.key)-standings"), sport: sport)
            #expect(rows.count == 32)
            for row in rows {
                #expect(sport.team(row.id)?.conference == row.conference)
                #expect(!sport.metric(row).isEmpty)
                #expect(sport.record(row).split(separator: "–").count == 3)
            }
            #expect(throws: (any Error).self) { try NBAParse.standings(fixture("\(sport.key)-standings")) }
        }
        let rows = try NBAParse.standings(fixture("nhl-standings"), sport: .nhl)
        for row in rows { #expect(Int(row.points ?? "") == 2 * row.wins + (Int(row.overtimeLosses ?? "") ?? 0)) }
    }
    @Test func exactTotalsAndDefensiveGroups() throws {
        for sport in [LabSport.nfl, .nhl] {
            let data = try fixture("\(sport.key)-players")
            let feed = try LabParse.teamLeaders(data, team: sport.defaultTeamID, sport: sport)
            #expect(feed.categories.count == sport.allLeaderCategories.count)
            let populatedCategory = sport == .nfl ? "receivingYards" : "points"
            #expect(feed.categories.first { $0.id == populatedCategory }?.leaders.count ?? 0 >= 5)
            #expect(feed.categories.flatMap(\.leaders).allSatisfy { $0.teamID == sport.defaultTeamID })
            for category in feed.categories {
                #expect(category.leaders.map(\.value) == category.leaders.map(\.value).sorted(by: >))
                #expect(Set(category.leaders.map(\.id)).count == category.leaders.count)
            }
            #expect(throws: (any Error).self) { try LabParse.teamLeaders(data, team: "wrong-team", sport: sport) }
        }
        let nfl = try LabParse.teamLeaders(fixture("nfl-players"), team: "17", sport: .nfl)
        let defensiveRows = try fixture("nfl-players")["results"].array.first { $0["name"].string == "defensive" }?["leaders"].array ?? []
        for key in ["sacks", "interceptions", "totalTackles"] {
            let category = try #require(nfl.categories.first { $0.id == key })
            for player in category.leaders {
                let source = defensiveRows.first { $0["athlete"]["id"].string == player.id }
                let value = source?["statistics"].array.flatMap { $0["stats"].array }.first { $0["name"].string == key }?["value"].number
                #expect(player.value == value)
            }
        }
        #expect(LabSport.nhl.allLeaderCategories.contains { $0.0 == "save_pct" })
        #expect(LabSport.nhl.allLeaderCategories.contains { $0.0 == "power_play_goals" })
    }
    @Test func nflStandingsGroupAllTeamsByDivisionWithoutChangingConferenceRanks() throws {
        let rows = try NBAParse.standings(fixture("nfl-standings"), sport: .nfl)
        for conference in ["AFC", "NFC"] {
            let groups = LabStandingsDivision.groups(rows.reversed(), sport: .nfl, conference: conference)
            #expect(groups.map(\.name) == ["East", "North", "South", "West"].map { "\(conference) \($0)" })
            #expect(groups.allSatisfy { $0.rows.count == 4 })
            #expect(Set(groups.flatMap(\.rows).map(\.id)) == Set(rows.filter { $0.conference == conference }.map(\.id)))
            for group in groups {
                #expect(group.rows.map(\.rank) == group.rows.map(\.rank).sorted())
                #expect(group.rows.allSatisfy { $0.conference == conference })
            }
        }
        let east = try #require(LabStandingsDivision.groups(rows, sport: .nfl, conference: "AFC").first)
        #expect(east.rows.map(\.id) == ["2", "17", "20", "15"]) // Bills, Patriots, Jets, Dolphins
        #expect(east.rows.map(\.rank) == rows.filter { ["2", "17", "20", "15"].contains($0.id) }.map(\.rank))
        let west = try #require(LabStandingsDivision.groups(rows, sport: .nfl, conference: "NFC").last)
        #expect(Set(west.rows.map(\.id)) == Set(["22", "14", "25", "26"]))
    }
    @Test func nflDivisionLeadersFollowConferenceSeedTiebreakOrder() throws {
        let rows = try NBAParse.standings(fixture("nfl-standings"), sport: .nfl)
        let leaders = LabStandingsDivision.leaderIDs(rows.reversed(), sport: .nfl)
        #expect(leaders.count == 8)
        #expect(leaders.contains("2")) // Buffalo leads the recorded AFC East.
        #expect(!leaders.contains("17")) // New England is in the same division.
        for conference in LabSport.nfl.conferences {
            for group in LabStandingsDivision.groups(rows, sport: .nfl, conference: conference) {
                #expect(group.rows.filter { leaders.contains($0.id) }.count == 1)
                #expect(leaders.contains(try #require(group.rows.first).id))
            }
        }
        #expect(LabStandingsDivision.leaderIDs([], sport: .nfl).isEmpty)
    }
    @Test func basketballAndHockeyDivisionCoverage() throws {
        for sport in [LabSport.nba, .nhl] {
            let rows = try NBAParse.standings(fixture("\(sport.key)-standings"), sport: sport)
            var groupedIDs: [String] = []
            for conference in sport.conferences {
                let groups = LabStandingsDivision.groups(rows.reversed(), sport: sport, conference: conference)
                #expect(groups.count == (sport == .nba ? 3 : 2))
                #expect(groups.allSatisfy { $0.rows.count == (sport == .nba ? 5 : 8) })
                #expect(groups.map(\.name) == sport.divisions(conference: conference))
                for group in groups {
                    #expect(group.rows.map(\.rank) == group.rows.map(\.rank).sorted())
                    #expect(group.rows.allSatisfy { $0.conference == conference })
                }
                groupedIDs += groups.flatMap(\.rows).map(\.id)
            }
            #expect(groupedIDs.count == sport.teamCount)
            #expect(Set(groupedIDs) == Set(rows.map(\.id)))
        }
        #expect(LabSport.nba.team("2")?.division == "Atlantic")
        #expect(LabSport.nba.team("13")?.division == "Pacific")
        #expect(LabSport.nhl.team("1")?.division == "Atlantic")
        #expect(LabSport.nhl.team("129764")?.division == "Central")
        #expect(LabSport.mlb.hasDivisionStandings)
        #expect(LabStandingsDivision.groups([], sport: .mlb, conference: "AL").map(\.name) == ["East", "Central", "West"])
    }
    @Test func basketballDivisionGamesBehindUsesItsOwnLeader() {
        func row(_ wins: Int, _ losses: Int) -> NBAStanding {
            NBAStanding(id: "2", conference: "East", rank: 7, wins: wins, losses: losses,
                        pct: ".500", gamesBehind: "9", streak: "W1", lastTen: "", pointsFor: 100, pointsAgainst: 100)
        }
        let leader = row(7, 2)
        #expect(leader.gamesBehindDivisionLeader(leader) == "—")
        #expect(row(6, 2).gamesBehindDivisionLeader(leader) == "0.5")
        #expect(row(5, 4).gamesBehindDivisionLeader(leader) == "2.0")
        #expect(leader.gamesBehind == "9") // Overall retains the source's conference value.
        #expect(LabSport.nfl.standingsMetric == "GB")
        #expect(LabSport.nfl.metric(leader) == "9.0")
        #expect(LabSport.nfl.record(leader) == "7–2–—")
    }
    @Test func tiesAndOvertimeLosses() {
        func game(_ own: Int, _ other: Int, periods: [Int], status: String) -> NBAGame {
            NBAGame(id: "1", date: .now,
                    home: NBASide(teamID: "1", abbreviation: "BOS", name: "Boston", score: own, quarters: periods),
                    away: NBASide(teamID: "2", abbreviation: "BUF", name: "Buffalo", score: other, quarters: []),
                    state: "post", status: status, completed: true, venue: "", broadcast: "")
        }
        let tie = game(24, 24, periods: [7, 7, 7, 3, 0], status: "Final/OT")
        #expect(tie.isFinal && tie.won("1") == nil)
        #expect(LabSport.nfl.result(tie, team: "1") == "T")
        let overtime = game(2, 3, periods: [1, 0, 1, 0], status: "Final/OT")
        #expect(LabSport.nhl.result(overtime, team: "1") == "OTL")
        #expect(LabSport.nhl.result(overtime, team: "2") == "W")
    }
    @Test @MainActor func newSportsKeepStoresSeparateAndUseConfiguredSnapshots() {
        let nfl = NBASession(team: LabSport.nfl.defaultTeam)
        let nhl = NBASession(team: LabSport.nhl.defaultTeam)
        #expect(nfl.jobs("social") == ["social"])
        #expect(nhl.jobs("social") == ["social"])
        #expect(nfl.schedule !== nhl.schedule)
        #expect(nfl.teamLeaders !== nhl.teamLeaders)
    }
}
private final class FourSportFixtureToken: NSObject {}
