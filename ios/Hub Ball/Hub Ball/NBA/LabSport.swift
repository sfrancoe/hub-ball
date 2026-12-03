import Foundation

/// Shared presentation configuration for the private four-sport Lab.
/// Team IDs are provider-local: always pair them with a sport.
nonisolated enum LabSport: String, CaseIterable, Codable, Sendable {
    static let leagueBarOrder: [Self] = [.mlb, .nhl, .nba, .nfl]
    case mlb = "MLB", nba = "NBA", nfl = "NFL", nhl = "NHL"
    var key: String { rawValue.lowercased() }
    var emoji: String {
        switch self { case .mlb: "⚾️"; case .nba: "🏀"; case .nfl: "🏈"; case .nhl: "🏒" }
    }
    var path: String {
        switch self { case .mlb: "baseball/mlb"; case .nba: "basketball/nba"; case .nfl: "football/nfl"; case .nhl: "hockey/nhl" }
    }
    var symbol: String? {
        switch self { case .mlb: "baseball.fill"; case .nba: "basketball.fill"; case .nfl: "american.football.fill"; case .nhl: nil }
    }
    var conferences: [String] { self == .nfl ? ["AFC", "NFC"] : self == .mlb ? ["AL", "NL"] : ["East", "West"] }
    var hasDivisionStandings: Bool { true }
    func divisions(conference: String) -> [String] {
        guard conferences.contains(conference) else { return [] }
        switch self {
        case .nba: return conference == "East" ? ["Atlantic", "Central", "Southeast"] : ["Northwest", "Pacific", "Southwest"]
        case .nfl: return ["East", "North", "South", "West"]
        case .nhl: return conference == "East" ? ["Atlantic", "Metropolitan"] : ["Central", "Pacific"]
        case .mlb: return ["East", "Central", "West"]
        }
    }
    var teamCount: Int { self == .nba || self == .mlb ? 30 : 32 }
    var defaultTeamID: String { self == .nfl ? "17" : self == .nhl ? "1" : "2" }
    var teams: [NBATeam] {
        switch self { case .mlb: Self.mlbTeams; case .nfl: Self.nflTeams; case .nhl: Self.nhlTeams; case .nba: NBATeam.all }
    }
    func team(_ id: String) -> NBATeam? { teams.first { $0.id == id } }
    var defaultTeam: NBATeam { team(defaultTeamID)! }
    private static let mlbTeams = readTeams("mlb-lab")
    private static let nflTeams = readTeams("nfl")
    private static let nhlTeams = readTeams("nhl")
    private static func readTeams(_ name: String) -> [NBATeam] {
        guard let url = Bundle.main.url(forResource: "\(name)-teams", withExtension: "json"),
              let data = try? Data(contentsOf: url), let teams = try? JSONDecoder().decode([NBATeam].self, from: data) else { return [] }
        return teams
    }
    static var nbaThreesKey: String {
        #if HUB_NBA_PROTOTYPE || HUB_FOUR_SPORTS
        "threePointersPerGame"
        #else
        "threePointFieldGoalsMade"
        #endif
    }
    static var nbaThreesShort: String {
        #if HUB_NBA_PROTOTYPE || HUB_FOUR_SPORTS
        "3PM/G"
        #else
        "3PM"
        #endif
    }
    static var nbaThreesLabel: String {
        #if HUB_NBA_PROTOTYPE || HUB_FOUR_SPORTS
        "Three-pointers made per game"
        #else
        "Three-pointers made, season total"
        #endif
    }
    var leaderCategories: [(String, String, String)] {
        switch self {
        case .mlb:
            [MLBPlayerStat.homeRuns, .rbi, .hits, .runs, .doubles, .stolenBases].map { ($0.rawValue, $0.title, $0.label) }
        case .nfl:
            [("passingYards", "Passing", "Passing yards"), ("receivingYards", "Receiving", "Receiving yards"),
             ("rushingYards", "Rushing", "Rushing yards"), ("totalTackles", "Tackles", "Total tackles"),
             ("sacks", "Sacks", "Defensive sacks"), ("interceptions", "INT", "Defensive interceptions")]
        case .nhl:
            NHLPlayerGroup.skaters.columns.map { ($0.rawValue, $0.title, $0.label) }
        default:
            [("pointsPerGame", "PPG", "Points per game"), ("assistsPerGame", "Assts", "Assists per game"),
             ("reboundsPerGame", "Rebs", "Rebounds per game"), ("blocksPerGame", "Blocks", "Blocks per game"),
             ("stealsPerGame", "Steals", "Steals per game"), (Self.nbaThreesKey, Self.nbaThreesShort, Self.nbaThreesLabel)]
        }
    }
    func leaderColumns(_ side: LabLeaderSide) -> [LabLeaderColumn] {
        let specs: [(String, String, String)]
        switch (self, side) {
        case (.nba, .offense):
            specs = [("pointsPerGame", "PPG", "Points per game"), ("assistsPerGame", "AST", "Assists per game"),
                     ("avgOffensiveRebounds", "OREB", "Offensive rebounds per game"),
                     (Self.nbaThreesKey, Self.nbaThreesShort, Self.nbaThreesLabel),
                     ("fieldGoalPct", "FG%", "Field goal percentage"), ("threePointPct", "3P%", "Three-point percentage"),
                     ("freeThrowPct", "FT%", "Free throw percentage"), ("avgTurnovers", "TOV", "Turnovers per game")]
        case (.nba, .defense):
            specs = [("stealsPerGame", "STL", "Steals per game"), ("blocksPerGame", "BLK", "Blocks per game"),
                     ("avgDefensiveRebounds", "DREB", "Defensive rebounds per game"),
                     ("reboundsPerGame", "REB", "Total rebounds per game"), ("avgFouls", "PF", "Personal fouls per game")]
        case (.nfl, .offense):
            specs = [("passingYards", "PASS", "Passing yards"), ("passingTouchdowns", "P TD", "Passing touchdowns"),
                     ("rushingYards", "RUSH", "Rushing yards"), ("rushingTouchdowns", "R TD", "Rushing touchdowns"),
                     ("receivingYards", "REC", "Receiving yards"), ("receivingTouchdowns", "C TD", "Receiving touchdowns"),
                     ("receptions", "CATCH", "Receptions")]
        case (.nfl, .defense):
            specs = [("totalTackles", "TKL", "Total tackles"), ("soloTackles", "SOLO", "Solo tackles"),
                     ("sacks", "SACK", "Defensive sacks"), ("interceptions", "INT", "Defensive interceptions"),
                     ("passesDefended", "PD", "Passes defended"), ("fumblesForced", "FF", "Forced fumbles")]
        case (.nhl, .offense): specs = NHLPlayerGroup.skaters.columns.map { ($0.rawValue, $0.title, $0.label) }
        case (.nhl, .defense): specs = NHLPlayerGroup.goalies.columns.map { ($0.rawValue, $0.title, $0.label) }
        case (.mlb, .offense): specs = MLBPlayerGroup.batting.columns.map { ($0.rawValue, $0.title, $0.label) }
        case (.mlb, .defense): specs = MLBPlayerGroup.pitching.columns.map { ($0.rawValue, $0.title, $0.label) }
        }
        return specs.map { LabLeaderColumn(id: $0.0, short: $0.1, label: $0.2) }
    }
    static let nbaPlayingTimeColumns = [
        LabLeaderColumn(id: "gamesPlayed", short: "GP", label: "Games played"),
        LabLeaderColumn(id: "avgMinutes", short: "MIN", label: "Minutes per game")
    ]

    func tableLeaderColumns(_ side: LabLeaderSide) -> [LabLeaderColumn] {
        self == .nba ? leaderColumns(.offense) + leaderColumns(.defense) : leaderColumns(side)
    }
    func homeLeaderColumns(_ side: LabLeaderSide) -> [LabLeaderColumn] {
        switch self {
        case .nba: tableLeaderColumns(side)
        case .nfl: NFLPlayerGroup.homeStats(side).map(\.leaderColumn)
        case .mlb: (side == .offense ? MLBPlayerGroup.batting : .pitching).columns.map(\.leaderColumn)
        case .nhl: (side == .offense ? NHLPlayerGroup.skaters : .goalies).columns.map(\.leaderColumn)
        }
    }
    var allLeaderCategories: [(String, String, String)] {
        if self == .nhl { return NHLPlayerStat.allCases.map { ($0.rawValue, $0.title, $0.label) } }
        if self == .mlb { return MLBPlayerStat.allCases.map { ($0.rawValue, $0.title, $0.label) } }
        var result = leaderCategories
        for column in LabLeaderSide.allCases.flatMap({ leaderColumns($0) }) where !result.contains(where: { $0.0 == column.id }) {
            result.append((column.id, column.short, column.label))
        }
        if self == .nfl {
            for column in NFLPlayerStat.allCases.map(\.leaderColumn) where !result.contains(where: { $0.0 == column.id }) {
                result.append((column.id, column.short, column.label))
            }
        }
        return result
    }
    var standingsMetric: String { self == .nhl ? "PTS" : "GB" }
    func metric(_ row: NBAStanding) -> String {
        self == .nhl ? row.points ?? "—" : row.displayedGamesBehind
    }
    func record(_ row: NBAStanding, omitZeroTies: Bool = false) -> String {
        let winsAndLosses = "\(row.wins)–\(row.losses)"
        switch self {
        case .nhl: return "\(winsAndLosses)–\(row.overtimeLosses ?? "—")"
        case .nfl where !omitZeroTies || row.ties != "0": return "\(winsAndLosses)–\(row.ties ?? "—")"
        default: return winsAndLosses
        }
    }
    func periodLabel(_ index: Int, status: String) -> String {
        if self == .mlb { return String(index + 1) }
        if self == .nhl {
            if index < 3 { return "P\(index + 1)" }
            if index == 3 { return "OT" }
            return status.contains("SO") ? "SO" : "OT\(index - 2)"
        }
        return index < 4 ? "Q\(index + 1)" : "OT\(index - 3)"
    }
    func result(_ game: NBAGame, team: String, abbreviated: Bool = true) -> String {
        if game.home.score == game.away.score { return "T" }
        if game.won(team) == true { return abbreviated ? "W" : "Won" }
        if self == .nhl && (game.home.quarters.count > 3 || game.status.contains("OT") || game.status.contains("SO")) { return "OTL" }
        return abbreviated ? "L" : "Lost"
    }
}
