import Foundation
import Testing
@testable import Hub_Ball

struct LabRosterTests {
    private func entry(_ id: Int, jersey: String, team: String = "17", sport: LabSport = .nfl) -> LabRosterEntry {
        .init(providerID: id, name: "Player \(id)", position: "OT", jersey: jersey, teamID: team, sport: sport)
    }
    @Test func jerseySortIsNumericPreservesZeroAndKeepsMissingLast() {
        let roster = [entry(1, jersey: "10"), entry(2, jersey: "2"), entry(3, jersey: "0"), entry(4, jersey: "00"), entry(5, jersey: ""), entry(6, jersey: "—")]
        let rows = LabLeaderTable.allPlayerRows(nil, roster: roster, columns: [], sort: "jersey", ascending: true)
        #expect(rows.map(\.athleteID) == [3, 4, 2, 1, 5, 6].map { "bdl-nfl-\($0)" })
        #expect(LabLeaderTable.ordered(rows, sort: "jersey", ascending: false).map(\.athleteID) == [1, 2, 4, 3, 5, 6].map { "bdl-nfl-\($0)" })
        #expect(rows.allSatisfy { $0.stats.isEmpty })
        #expect(LabLeaderTable.jerseyNumber("-1") == nil)
        #expect(LabLeaderTable.jerseyNumber("00") == 0)
    }
    @Test func allPlayersJoinsAllStatsWithoutDroppingReservesOrMixingTeams() throws {
        for sport in LabSport.allCases {
            let roster = [entry(1, jersey: "55", team: "A", sport: sport), entry(2, jersey: "2", team: "A", sport: sport)]
            let id = roster[0].selection.athleteID
            let columns = LabStatsGroup.allPlayers.columns(for: sport)
            let feed = NBALeaders(season: "2026", categories: columns.map { column in
                .init(id: column.id, label: column.label, abbreviation: column.short, leaders: [
                    .init(id: id, name: "Player 1", teamID: "A", display: "0", value: 0),
                    .init(id: id, name: "Player 1", teamID: "B", display: "99", value: 99),
                    .init(id: "former", name: "Former teammate", teamID: "A", display: "10", value: 10)
                ])
            })
            for sort in columns.map(\.id) + ["jersey", "name"] {
                for ascending in [true, false] {
                    let rows = LabLeaderTable.allPlayerRows(feed, roster: roster, columns: columns, sort: sort, ascending: ascending)
                    #expect(rows.count == 2)
                    let populated = try #require(rows.first { $0.athleteID == id })
                    #expect(Set(populated.stats.keys) == Set(columns.map(\.id)))
                    #expect(populated.stats.values.allSatisfy { $0.value == 0 })
                    #expect(rows.first { $0.athleteID != id }?.stats.isEmpty == true)
                }
            }
        }
    }
    @Test func groupsHaveTheRequestedOrderAndNBAStatsAreSeparated() {
        #expect(LabStatsGroup.groups(for: .nfl).map { $0.title(for: .nfl) } == ["Offense", "Defense", "Fantasy", "All Players"])
        #expect(LabStatsGroup.groups(for: .nhl).map { $0.title(for: .nhl) } == ["Skaters", "Goalies", "All Players"])
        #expect(LabStatsGroup.groups(for: .nba).map { $0.title(for: .nba) } == ["Offense", "Defense", "All Players"])
        #expect(LabStatsGroup.groups(for: .mlb).map { $0.title(for: .mlb) } == ["Batting", "Pitching", "Fielding", "All Players"])
        let offense = Set(LabStatsGroup.offense.columns(for: .nba).map(\.id))
        let defense = Set(LabStatsGroup.defense.columns(for: .nba).map(\.id))
        #expect(offense.isDisjoint(with: defense))
        #expect(offense.contains("pointsPerGame") && !offense.contains("blocksPerGame"))
        #expect(defense.contains("blocksPerGame") && !defense.contains("pointsPerGame"))
        #expect(Set(LabStatsGroup.allPlayers.columns(for: .nba).map(\.id)) == offense.union(defense))
        #expect(LabStatsGroup.allPlayers.columns(for: .nfl).contains { $0.id == "fieldGoalsMade" })
    }
    @Test func nbaJerseyDecodesWithoutInvalidatingOlderSavedPlayers() throws {
        let data = Data(#"{"id":9,"first_name":"Reserve","last_name":"Player","jersey_number":"00"}"#.utf8)
        let player = try BDLPlayer(NBAParse.json(data))
        #expect(player.jersey == "00")
        let old = Data(#"{"id":9,"name":"Reserve Player","position":"C"}"#.utf8)
        #expect(try JSONDecoder().decode(BDLPlayer.self, from: old).jersey == nil)
    }
}
