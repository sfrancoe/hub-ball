import Foundation
import Testing
@testable import Hub_Ball

@MainActor struct LastGameTableTests {
    private func game(_ team: NBATeam) -> NBAGame {
        let away = NBASide(teamID: team.id, abbreviation: team.abbreviation, name: team.name,
                           score: 7, quarters: [1, 2, 3, 1], hits: 9, errors: 0)
        let home = NBASide(teamID: "other", abbreviation: "OPP", name: "Opponent", score: 0, quarters: [0, 0, 0, 0])
        return NBAGame(id: "final", date: .now, home: home, away: away, state: "post", status: "Final",
                       completed: true, venue: "", broadcast: "")
    }

    @Test func shootingMakesMustReconcileWithFinalScore() throws {
        let team = NBATeam.boston
        let game = game(team)
        func summary(freeThrows: String) throws -> LabLastGameTable {
            let player = NBAPlayerLine(id: "p", name: "Player", position: "G", starter: true, didNotPlay: false,
                                      stats: ["PTS": "7", "FG": "2-4", "3PT": "1-2", "FT": freeThrows])
            let box = NBABoxScore(game: game, teams: [NBABoxTeam(id: team.id, stats: [], players: [player])])
            return try #require(LabLastGameTable.summary(game: game, box: box, team: team).last)
        }
        let makes = try summary(freeThrows: "2-2")
        #expect(makes.columns == ["FGM", "3PM", "FTM"])
        #expect(makes.rows.map(\.values) == [["2", "1", "2"], ["—", "—", "—"]])
        let incomplete = try summary(freeThrows: "1-2")
        #expect(incomplete.columns == ["Q1", "Q2", "Q3", "Q4"])
    }

    @Test func basketballPercentagesUseAttemptsAndTurnoversKeepTheirAttribution() throws {
        let team = NBATeam.boston
        let game = game(team)
        let shooting = [("5", "2-3", "1-2", "0-0"), ("2", "0-2", "0-0", "2-2")]
        let players: [NBAPlayerLine] = (0..<5).map { i in
            let (points, fg, three, ft) = i < shooting.count ? shooting[i] : ("0", "0-0", "0-0", "0-0")
            let stats = ["MIN": "48:00", "PTS": points, "FG": fg, "3PT": three, "FT": ft,
                         "OREB": "1", "DREB": "3", "PF": "2", "AST": "1", "STL": "0", "BLK": "0", "TO": "2"]
            return NBAPlayerLine(id: String(i), name: "Player \(i)", position: "", starter: true,
                                 didNotPlay: false, stats: stats)
        }
        let opponent = NBABoxTeam(id: "other", stats: [NBAStat(id: "totalTurnovers", label: "Turnovers",
                                                               display: "13", value: 13)], players: [])
        func tables(_ players: [NBAPlayerLine]) -> [LabLastGameTable] {
            let box = NBABoxScore(game: game, teams: [NBABoxTeam(id: team.id, stats: [], players: players), opponent])
            return LabLastGameTable.summary(game: game, box: box, team: team)
        }
        let summary = tables(players)
        let leaders = try #require(summary.first)
        #expect(leaders.columns == ["MIN", "PTS", "FG%", "REB", "AST", "3PM", "3P%", "TO", "STL", "BLK", "FT"])
        #expect(leaders.rows[0].values == ["48:00", "5", "67", "—", "1", "1", "50", "2", "0", "0", "0-0"])
        #expect(leaders.rows[1].values == ["48:00", "2", "0", "—", "1", "0", "—", "2", "0", "0", "2-2"])
        let comparison = try #require(summary.last)
        #expect(comparison.columns == ["FGM", "FG%", "3PM", "3P%", "FTM", "OREB", "DREB", "AST", "STL", "BLK", "PF", "TO"])
        #expect(comparison.rows[0].values == ["2", "40", "1", "50", "2", "5", "15", "5", "0", "0", "10", "10"])
        #expect(comparison.rows[1].values.last == "13")
        let incomplete = try #require(tables(Array(players.dropLast())).last)
        #expect(incomplete.columns == ["FGM", "3PM", "FTM", "TO"])
    }

    @Test func reportedShootingPercentagesRoundToWholeNumbers() throws {
        let team = NBATeam.boston
        let game = game(team)
        let stats = [NBAStat(id: "fieldGoalPct", label: "FG%", display: "45.4", value: 45.4),
                     NBAStat(id: "threePointFieldGoalPct", label: "3P%", display: "37.5%", value: 37.5),
                     NBAStat(id: "offensiveRebounds", label: "Offensive rebounds", display: "0", value: 0),
                     NBAStat(id: "defensiveRebounds", label: "Defensive rebounds", display: "27", value: 27),
                     NBAStat(id: "fouls", label: "Personal fouls", display: "17", value: 17)]
        let box = NBABoxScore(game: game, teams: [NBABoxTeam(id: team.id, stats: stats, players: [])])
        let comparison = try #require(LabLastGameTable.summary(game: game, box: box, team: team).last)
        #expect(comparison.columns == ["FG%", "3P%", "OREB", "DREB", "PF"])
        #expect(comparison.rows.map(\.values) == [["45", "38", "0", "27", "17"], ["—", "—", "—", "—", "—"]])
    }

    @Test func baseballUsesLineScoreWhenPlayerBoxIsUnavailable() throws {
        let team = LabSport.mlb.defaultTeam
        let tables = LabLastGameTable.summary(game: game(team), box: nil, team: team)
        let table = try #require(tables.first)
        #expect(tables.count == 1 && table.title == "Team")
        #expect(table.columns == ["R", "H", "E"])
        #expect(table.rows.map(\.values) == [["7", "9", "0"], ["0", "—", "—"]])
    }
}
