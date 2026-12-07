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

    @Test func nbaHighlightPicksTopScorerWithTiebreakers() throws {
        let team = NBATeam.boston
        let finalGame = game(team)
        let players = [
            NBAPlayerLine(id: "dnp", name: "Inactive Star", position: "F", starter: false, didNotPlay: true,
                          stats: ["PTS": "40", "REB": "10", "AST": "5"]),
            NBAPlayerLine(id: "p1", name: "Jaylen Brown", position: "G", starter: true, didNotPlay: false,
                          stats: ["PTS": "27", "REB": "4", "AST": "3"]),
            NBAPlayerLine(id: "p2", name: "Jayson Tatum", position: "F", starter: true, didNotPlay: false,
                          stats: ["PTS": "27", "REB": "6", "AST": "6"]),
        ]
        let opponent = NBABoxTeam(id: "other", stats: [], players: [
            NBAPlayerLine(id: "opp", name: "Opposing Scorer", position: "G", starter: true, didNotPlay: false,
                          stats: ["PTS": "35", "REB": "5", "AST": "4"]),
        ])
        let box = NBABoxScore(game: finalGame, teams: [NBABoxTeam(id: team.id, stats: [], players: players), opponent])
        let highlight = try #require(LabLastGameHighlight.summary(game: finalGame, box: box, team: team))
        #expect(highlight.playerName == "Jayson Tatum")
        #expect(highlight.athleteID == "p2")
        #expect(highlight.statLine == "27 PTS, 6 REB, 6 AST")
        #expect(highlight.accessibilityStatLine == "27 points, 6 rebounds, 6 assists")
    }

    @Test func nhlHighlightPicksTopScorerAndSkipsShutouts() throws {
        let team = LabSport.nhl.defaultTeam
        let finalGame = game(team)
        let players = [
            NBAPlayerLine(id: "g1", name: "Jeremy Swayman", position: "G", starter: true, didNotPlay: false,
                          stats: ["SV": "32", "GA": "1"]),
            NBAPlayerLine(id: "s1", name: "Brad Marchand", position: "LW", starter: true, didNotPlay: false,
                          stats: ["G": "0", "A": "2", "PTS": "2", "SOG": "4"]),
            NBAPlayerLine(id: "s2", name: "David Pastrnak", position: "RW", starter: true, didNotPlay: false,
                          stats: ["G": "2", "A": "0", "PTS": "2", "SOG": "5"]),
        ]
        let box = NBABoxScore(game: finalGame, teams: [NBABoxTeam(id: team.id, stats: [], players: players)])
        let highlight = try #require(LabLastGameHighlight.summary(game: finalGame, box: box, team: team))
        #expect(highlight.playerName == "David Pastrnak")
        #expect(highlight.statLine == "2 PTS (2G, 0A)")
        #expect(highlight.accessibilityStatLine == "2 points, 2 goals, 0 assists")

        let shutoutBox = NBABoxScore(game: finalGame, teams: [NBABoxTeam(id: team.id, stats: [], players: [
            NBAPlayerLine(id: "s3", name: "Charlie McAvoy", position: "D", starter: true, didNotPlay: false,
                          stats: ["G": "0", "A": "0", "PTS": "0", "SOG": "6"]),
        ])])
        #expect(LabLastGameHighlight.summary(game: finalGame, box: shutoutBox, team: team) == nil)
    }

    @Test func nflHighlightShowsPrimaryQuarterbackLine() throws {
        let team = LabSport.nfl.defaultTeam
        let finalGame = game(team)
        let players = [
            NBAPlayerLine(id: "wr", name: "Trick Receiver", position: "WR", starter: true, didNotPlay: false,
                          stats: ["C/ATT": "1/1", "PASS": "42", "P TD": "1", "P INT": "0"]),
            NBAPlayerLine(id: "qb", name: "Drake Maye", position: "QB", starter: true, didNotPlay: false,
                          stats: ["C/ATT": "22/30", "PASS": "285", "P TD": "3", "P INT": "1", "R TD": "1"]),
        ]
        let box = NBABoxScore(game: finalGame, teams: [NBABoxTeam(id: team.id, stats: [], players: players)])
        let highlight = try #require(LabLastGameHighlight.summary(game: finalGame, box: box, team: team))
        #expect(highlight.playerName == "Drake Maye")
        #expect(highlight.athleteID == "qb")
        #expect(highlight.statLine == "22/30, 285 YDS, 3 TD, 1 INT")
        #expect(highlight.accessibilityStatLine == "22 of 30 completions, 285 passing yards, 3 touchdowns, 1 interception")
    }

    @Test func highlightIgnoresBaseballAndMismatchedBoxes() {
        let mlbTeam = LabSport.mlb.defaultTeam
        let mlbGame = game(mlbTeam)
        let mlbBox = NBABoxScore(game: mlbGame, teams: [NBABoxTeam(id: mlbTeam.id, stats: [], players: [
            NBAPlayerLine(id: "b1", name: "Rafael Devers", position: "3B", starter: true, didNotPlay: false,
                          stats: ["bat-H": "3", "bat-HR": "2"]),
        ])])
        #expect(LabLastGameHighlight.summary(game: mlbGame, box: mlbBox, team: mlbTeam) == nil)

        let nbaTeam = NBATeam.boston
        let otherGame = NBAGame(id: "other-game", date: .now, home: mlbGame.home, away: mlbGame.away,
                                state: "post", status: "Final", completed: true, venue: "", broadcast: "")
        let mismatchedBox = NBABoxScore(game: otherGame, teams: [NBABoxTeam(id: nbaTeam.id, stats: [], players: [
            NBAPlayerLine(id: "p1", name: "Jayson Tatum", position: "F", starter: true, didNotPlay: false, stats: ["PTS": "30"]),
        ])])
        #expect(LabLastGameHighlight.summary(game: game(nbaTeam), box: mismatchedBox, team: nbaTeam) == nil)
    }
}
