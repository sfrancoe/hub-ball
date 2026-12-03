import Foundation
import Testing
@testable import Hub_Ball

@MainActor struct PlayerProfileNavigationTests {
    @Test func homeSummaryRetainsPlayerIdentityWithoutLinkingTeamRows() throws {
        let team = NBATeam.boston
        let home = NBASide(teamID: team.id, abbreviation: "BOS", name: "Boston", score: 8, quarters: [8])
        let away = NBASide(teamID: "other", abbreviation: "OPP", name: "Opponent", score: 0, quarters: [0])
        let game = NBAGame(id: "final", date: .now, home: home, away: away, state: "post", status: "Final",
                           completed: true, venue: "", broadcast: "")
        let player = NBAPlayerLine(id: "bdl-123", name: "Profile Player", position: "G", starter: true,
                                   didNotPlay: false, stats: ["PTS": "8"])
        let box = NBABoxScore(game: game, teams: [NBABoxTeam(id: team.id, stats: [], players: [player])])
        let tables = LabLastGameTable.summary(game: game, box: box, team: team)
        let row = try #require(tables.first?.rows.first)
        #expect(row.athleteID == player.id)
        #expect(row.name == player.name)
        #expect(tables.filter(\.isTeamComparison).flatMap(\.rows).allSatisfy { $0.athleteID == nil })
    }
}
