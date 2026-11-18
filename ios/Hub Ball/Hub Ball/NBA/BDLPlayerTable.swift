import Foundation

nonisolated enum BDLPlayerTable {
    static let rosterColumns: [BDLCareerStat] = [
        .pts, .reb, .ast, .stl, .blk, .min, .games, .fgPct, .fg3Pct, .ftPct,
        .fgm, .fga, .fg3m, .fg3a, .ftm, .fta, .oreb, .dreb, .turnover, .pf, .plusMinus
    ]

    static func players(_ players: [BDLPlayer], stats: [Int: BDLCareerLine], sort: String, ascending: Bool) -> [BDLPlayer] {
        players.sorted { lhs, rhs in
            if let stat = BDLCareerStat(rawValue: sort),
               let order = numericOrder(stats[lhs.id]?.value(stat, perGame: true),
                                        stats[rhs.id]?.value(stat, perGame: true), ascending: ascending) {
                return order
            }
            let names = lhs.name.localizedStandardCompare(rhs.name)
            if names != .orderedSame { return sort == "name" && !ascending ? names == .orderedDescending : names == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    static func seasons(_ snapshot: BDLCareerSnapshot, sort: String, ascending: Bool, perGame: Bool) -> [Int] {
        snapshot.seasons.keys.filter { snapshot.seasons[$0]!.games > 0 }.sorted { lhs, rhs in
            if let stat = BDLCareerStat(rawValue: sort),
               let order = numericOrder(snapshot.seasons[lhs]?.value(stat, perGame: perGame),
                                        snapshot.seasons[rhs]?.value(stat, perGame: perGame), ascending: ascending) {
                return order
            }
            return sort == "season" && ascending ? lhs < rhs : lhs > rhs
        }
    }

    private static func numericOrder(_ lhs: Double?, _ rhs: Double?, ascending: Bool) -> Bool? {
        switch (lhs, rhs) {
        case let (left?, right?) where left != right: return ascending ? left < right : left > right
        case (nil, .some): return false
        case (.some, nil): return true
        default: return nil
        }
    }

    static func display(_ stat: BDLCareerStat, line: BDLCareerLine?, perGame: Bool) -> String {
        guard let value = line?.value(stat, perGame: perGame) else { return "—" }
        let fractional = stat.shootingPair != nil || stat == .min || (perGame && stat != .games)
        return value.formatted(.number.precision(.fractionLength(fractional ? 1 : 0)))
    }
}
