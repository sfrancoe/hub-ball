import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct LabLeaderTableTests {
    @Test func nbaHomeKeepsEveryStatsColumnAndPlayersWithMissingPrimaryStat() {
        let columns = LabSport.nba.tableLeaderColumns(.offense)
        #expect(LabSport.nba.homeLeaderColumns(.offense).map(\.id) == columns.map(\.id))
        let feed = NBALeaders(season: "Test", categories: columns.map { column in
            NBALeaderCategory(id: column.id, label: column.label, abbreviation: column.short, leaders: [
                NBALeader(id: column.id, name: "Player \(column.id)", teamID: "2", display: "1", value: 1)
            ])
        })
        for column in columns {
            let rows = LabLeaderTable.homeRows(feed, sport: .nba, sort: column.id, ascending: false)
            #expect(rows.count == columns.count)
            #expect(rows.first?.stats[column.id]?.display == "1")
        }
    }
    @Test func footballHomeFiltersBySideAndKeepsMembershipAcrossSortDirections() throws {
        let categories = LabSport.nfl.allLeaderCategories
        let feed = NBALeaders(season: "2026", categories: categories.enumerated().map { index, category in
            NBALeaderCategory(id: category.0, label: category.2, abbreviation: category.1, leaders: [
                NBALeader(id: String(index), name: "Player \(index)", teamID: "17", display: "0", value: 0)
            ])
        })
        for side in LabLeaderSide.allCases {
            let stats = NFLPlayerGroup.homeStats(side).filter { $0 != .games }
            let keys = Set(stats.map(\.leaderKey))
            let expectedIDs = Set(categories.indices.filter { keys.contains(categories[$0].0) }.map { "17:\($0)" })
            for key in NFLPlayerGroup.homeStats(side).map(\.leaderKey) + ["name"] {
                for ascending in [false, true] {
                    let rows = LabLeaderTable.homeRows(feed, sport: .nfl, sort: key, ascending: ascending, side: side)
                    #expect(Set(rows.map(\.id)) == expectedIDs)
                    #expect(rows.allSatisfy { !$0.stats.keys.contains("gamesPlayed") }) // GP-only row is excluded.
                    if keys.contains(key) {
                        #expect(rows.first?.stats[key]?.value == 0)
                        #expect(rows.dropFirst().allSatisfy { $0.stats[key] == nil })
                        #expect(LabLeaderTable.display(rows.last?.stats[key]) == "—")
                    }
                }
            }
        }
        #expect(LabLeaderTable.homeRows(nil, sport: .nfl, sort: "passingYards", ascending: false).isEmpty)
        let twoWay = NBALeaders(season: "2026", categories: ["passingYards", "sacks", "gamesPlayed"].map { key in
            NBALeaderCategory(id: key, label: key, abbreviation: key, leaders: [
                NBALeader(id: "both", name: "Two Way", teamID: "17", display: "0", value: 0)
            ])
        })
        for side in LabLeaderSide.allCases {
            #expect(LabLeaderTable.homeRows(twoWay, sport: .nfl, sort: "gamesPlayed", ascending: false, side: side).map(\.athleteID) == ["both"])
        }
    }

    @Test func sharedRosterProfilesWithoutAveragesRemainReachableAndMissing() throws {
        let identity = NBAProfileIdentity(id: "bdl-8", name: "No Statistics", teamID: "20")
        let reported = NBALeader(id: "bdl-7", name: "Reported Player", teamID: "20", display: "20", value: 20)
        let feed = NBALeaders(season: "2026", categories: [NBALeaderCategory(id: "pointsPerGame", label: "Points", abbreviation: "PPG", leaders: [reported])], profilePlayers: [identity])
        let restored = try JSONDecoder().decode(NBALeaders.self, from: JSONEncoder().encode(feed))
        for sort in ["name", "pointsPerGame", "reboundsPerGame"] {
            for ascending in [false, true] {
                let rows = LabLeaderTable.homeRows(restored, sport: .nba, sort: sort, ascending: ascending)
                #expect(rows.count == 2)
                let missing = try #require(rows.first { $0.athleteID == "bdl-8" })
                #expect(missing.stats.isEmpty)
                #expect(LabLeaderTable.display(missing.stats["pointsPerGame"]) == "—")
            }
        }
    }
    @Test func basketballHomeIncludesPlayersBeyondFiveInBothSortDirections() {
        let leaders = (1...12).map { index in
            NBALeader(id: String(index), name: "Player \(index)", teamID: "2", display: String(index), value: Double(index))
        }
        let feed = NBALeaders(season: "2026", categories: [
            NBALeaderCategory(id: "pointsPerGame", label: "Points", abbreviation: "PPG", leaders: leaders)
        ])
        for ascending in [false, true] {
            let rows = LabLeaderTable.homeRows(feed, sport: .nba, sort: "pointsPerGame", ascending: ascending)
            #expect(rows.count == 12)
            #expect(rows.map(\.athleteID) == (ascending ? Array(1...12) : Array((1...12).reversed())).map(String.init))
        }
    }

    @Test func basketballTableCombinesBothGroupsWithoutDroppingStats() throws {
        let columns = LabSport.nba.tableLeaderColumns(.offense)
        #expect(columns.count == 13)
        #expect(Set(columns.map(\.id)).count == columns.count)
        let rows = LabLeaderTable.rows(try feed(.nba), columns: columns, sort: "blocksPerGame", ascending: false, limit: nil)
        #expect(rows.allSatisfy { Set($0.stats.keys) == Set(columns.map(\.id)) })
        #expect(LabSport.nfl.tableLeaderColumns(.offense).map(\.id) == LabSport.nfl.leaderColumns(.offense).map(\.id))
    }
    @Test func boxSortingUsesNumbersAndKeepsMissingAndDNPAfterValues() {
        func player(_ id: String, _ name: String, _ value: String?, dnp: Bool = false) -> NBAPlayerLine {
            NBAPlayerLine(id: id, name: name, position: "", starter: false, didNotPlay: dnp,
                          stats: value.map { ["PTS": $0] } ?? [:])
        }
        let players = [player("a", "Alpha", "2"), player("b", "Bravo", "10"),
                       player("c", "Charlie", nil), player("d", "Delta", "99", dnp: true),
                       player("e", "Echo", "0")]
        #expect(LabBoxSort.rows(players, key: "PTS", ascending: false).map(\.id) == ["b", "a", "e", "c", "d"])
        #expect(LabBoxSort.rows(players, key: "PTS", ascending: true).map(\.id) == ["e", "a", "b", "c", "d"])
        #expect(LabBoxSort.rows(players, key: "name", ascending: false).map(\.id) == ["e", "d", "c", "b", "a"])
        #expect(LabBoxSort.value("1,234", key: "PASS") == [1234])
        #expect(LabBoxSort.value("1.5", key: "SACK") == [1.5])
        #expect(LabBoxSort.value("−12", key: "+/-") == [-12])
        #expect(LabBoxSort.value("32:45", key: "MIN") == [1965])
        #expect(LabBoxSort.value("32.5", key: "MIN") == [1950])
        #expect(LabBoxSort.value("10-20", key: "FG") == [10, 20])
        #expect(LabBoxSort.value("0/0", key: "FT") == [0, 0])
        #expect(LabBoxSort.value("3", key: "FG") == [3]) // NFL field goals are a count.
        #expect(LabBoxSort.value("—", key: "PTS") == nil)
    }
    private func feed(_ sport: LabSport) throws -> NBALeaders {
        let url = try #require(Bundle(for: LeaderTableFixtureToken.self).url(forResource: "\(sport.key)-table-statistics", withExtension: "json"))
        return try LabParse.teamLeaders(NBAParse.json(Data(contentsOf: url)), team: sport.defaultTeamID, sport: sport)
    }
    @Test func basketballRowsContainEveryReportedColumn() throws {
        let feed = try feed(.nba)
        for side in LabLeaderSide.allCases {
            let columns = LabSport.nba.leaderColumns(side)
            let rows = LabLeaderTable.rows(feed, columns: columns, sort: columns[0].id, ascending: false, limit: nil)
            #expect(rows.count == 2)
            #expect(rows.allSatisfy { Set($0.stats.keys) == Set(columns.map(\.id)) })
        }
        let tatum = try #require(feed.categories.first { $0.id == "pointsPerGame" }?.leaders.first)
        #expect(tatum.name == "Jayson Tatum" && tatum.display == "27.1")
        #if HUB_NBA_PROTOTYPE || HUB_FOUR_SPORTS
        let threes = try #require(feed.categories.first { $0.id == "threePointersPerGame" }?.leaders.first { $0.id == tatum.id })
        #expect(abs(threes.value - 2.3333333) < 0.0001)
        #else
        #expect(feed.categories.first { $0.id == "threePointFieldGoalsMade" }?.leaders.first { $0.id == tatum.id }?.value == 21)
        #endif
    }
    @Test func footballDefenseAndHockeyGoaliesUseCorrectGroups() throws {
        let football = try feed(.nfl)
        let sacks = try #require(football.categories.first { $0.id == "sacks" })
        #expect(sacks.leaders.contains { $0.value == 1.5 })
        #expect(!sacks.leaders.contains { $0.value == 20 }) // Passing sacks are sacks taken.
        let players = try [(1, "Jeremy Swayman"), (2, "Michael DiPietro")].map { id, name in
            try NHLPlayer(NBAParse.json(JSONSerialization.data(withJSONObject: ["id": id, "full_name": name, "position_code": "G", "teams": [["id": 51, "season": 2026]]])), season: 2026)
        }
        let hockey = BDLNHLParse.leaders(NHLPlayers.League(players: players, stats: [
            1: NHLSeasonLine(values: ["save_pct": 0.920, "goals_against_average": 2.207]),
            2: NHLSeasonLine(values: ["save_pct": 0.950])
        ], date: .now, checkedAt: .now), team: "1", season: 2026)
        let columns = LabSport.nhl.leaderColumns(.defense)
        let rows = LabLeaderTable.rows(hockey, columns: columns, sort: "save_pct", ascending: false, limit: nil)
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { Set($0.stats.keys).isSubset(of: Set(columns.map(\.id))) })
        #expect(rows.first?.stats["goals_against_average"] == nil)
        #expect(rows.first?.name == "Michael DiPietro")
        let swayman = try #require(rows.first { $0.name == "Jeremy Swayman" })
        #expect(swayman.stats["save_pct"]?.display == ".920")
        #expect(swayman.stats["goals_against_average"]?.value == 2.207)
    }
    @Test func sortsNumericallyKeepsStintsSeparateAndNeverMakesUpMissingValues() throws {
        func stat(_ player: String, _ team: String, _ value: Double) -> NBALeader {
            NBALeader(id: player, name: "Player \(player)", teamID: team, display: String(value), value: value)
        }
        let columns = [LabLeaderColumn(id: "points", short: "PTS", label: "Points"), LabLeaderColumn(id: "assists", short: "AST", label: "Assists")]
        let data = NBALeaders(season: "2026", categories: [
            NBALeaderCategory(id: "points", label: "", abbreviation: "", leaders: [stat("1", "A", 9), stat("2", "A", 100), stat("1", "B", 50)]),
            NBALeaderCategory(id: "assists", label: "", abbreviation: "", leaders: [stat("1", "A", 0), stat("3", "B", 4)])])
        let descending = LabLeaderTable.rows(data, columns: columns, sort: "points", ascending: false, limit: nil)
        #expect(descending.map(\.id) == ["A:2", "B:1", "A:1", "B:3"])
        let ascending = LabLeaderTable.rows(data, columns: columns, sort: "points", ascending: true, limit: nil)
        #expect(ascending.map(\.id) == ["A:1", "B:1", "A:2", "B:3"])
        #expect(LabLeaderTable.display(descending.first { $0.id == "B:1" }?.stats["assists"]) == "—")
        #expect(descending.first { $0.id == "A:1" }?.stats["assists"]?.value == 0)
        #expect(LabLeaderTable.rows(data, columns: columns, sort: "points", ascending: false, limit: 1).first?.id == "A:2")
    }
}
private final class LeaderTableFixtureToken: NSObject {}
