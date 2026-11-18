import Foundation

/// Stats-page choices are independent of Home's two-sided leader presentation.
nonisolated enum LabStatsGroup: String, CaseIterable, Sendable {
    case offense, defense, batting, pitching, fielding, fantasy, allPlayers

    static func groups(for sport: LabSport) -> [Self] {
        sport == .mlb ? [.batting, .pitching, .fielding, .allPlayers] : sport == .nfl ? [.offense, .defense, .fantasy, .allPlayers] : [.offense, .defense, .allPlayers]
    }
    func title(for sport: LabSport) -> String {
        switch self {
        case .offense: sport == .nhl ? "Skaters" : "Offense"
        case .defense: sport == .nhl ? "Goalies" : "Defense"
        case .batting: "Batting"
        case .pitching: "Pitching"
        case .fielding: "Fielding"
        case .fantasy: "Fantasy"
        case .allPlayers: "All Players"
        }
    }
    func columns(for sport: LabSport) -> [LabLeaderColumn] {
        switch self {
        case .offense: sport.leaderColumns(.offense)
        case .defense: sport.leaderColumns(.defense)
        case .batting: MLBPlayerGroup.batting.columns.map(\.leaderColumn)
        case .pitching: MLBPlayerGroup.pitching.columns.map(\.leaderColumn)
        case .fielding: MLBPlayerGroup.fielding.columns.map(\.leaderColumn)
        case .fantasy: []
        case .allPlayers: Self.allColumns(for: sport)
        }
    }
    private static func allColumns(for sport: LabSport) -> [LabLeaderColumn] {
        let groups: [Self] = sport == .mlb ? [.batting, .pitching, .fielding] : [.offense, .defense]
        var result: [LabLeaderColumn] = []
        for column in groups.flatMap({ $0.columns(for: sport) }) where !result.contains(where: { $0.id == column.id }) {
            result.append(column)
        }
        for spec in sport.allLeaderCategories where !result.contains(where: { $0.id == spec.0 }) {
            result.append(.init(id: spec.0, short: spec.1, label: spec.2))
        }
        return result
    }
    func initialSort(for sport: LabSport) -> String {
        if self == .fantasy { return "total" }
        if self == .allPlayers { return "jersey" }
        if sport == .nhl { return self == .offense ? NHLPlayerStat.points.rawValue : NHLPlayerStat.wins.rawValue }
        if sport == .mlb {
            return self == .batting ? MLBPlayerStat.homeRuns.rawValue : self == .pitching ? MLBPlayerStat.pitchStrikeouts.rawValue : MLBPlayerStat.putouts.rawValue
        }
        return columns(for: sport)[0].id
    }
}
