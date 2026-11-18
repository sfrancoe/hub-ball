import Foundation

nonisolated enum LabLeaderSide: String, CaseIterable, Sendable {
    case offense = "Offense", defense = "Defense"
}

nonisolated struct LabLeaderColumn: Identifiable, Sendable {
    let id: String
    let short: String
    let label: String
}

nonisolated struct LabLeaderRow: Identifiable, Sendable {
    let athleteID: String
    let teamID: String
    let name: String
    var stats: [String: NBALeader]
    var jersey: String? = nil
    var id: String { "\(teamID):\(athleteID)" }
}

nonisolated enum LabLeaderTable {
    static func homeRows(_ feed: NBALeaders?, sport: LabSport, sort: String, ascending: Bool, side: LabLeaderSide = .offense) -> [LabLeaderRow] {
        let columns = sport.homeLeaderColumns(side)
        let players = rows(feed, columns: columns, sort: sort, ascending: ascending, limit: nil)
        if sport == .nhl {
            let keys = Set((side == .offense ? NHLPlayerGroup.skaters : .goalies).columns.dropFirst().map(\.rawValue))
            return players.filter { $0.stats.keys.contains(where: keys.contains) }
        }
        if sport == .mlb {
            let keys = Set((side == .offense ? MLBPlayerGroup.batting : .pitching).columns.dropFirst().map(\.rawValue))
            return players.filter { row in row.stats.keys.contains(where: keys.contains) }
        }
        if sport == .nfl {
            // Games played alone does not establish offense or defense. A reported
            // zero in any stat for this side still counts; sorting never changes membership.
            let keys = Set(NFLPlayerGroup.homeStats(side).filter { $0 != .games }.map(\.leaderKey))
            return players.filter { row in row.stats.keys.contains(where: keys.contains) }
        }
        if sport == .nba { return players }
        return players.filter { sort == "name" || $0.stats[sort] != nil }
    }

    static func shortName(_ name: String) -> String {
        let parts = name.split(whereSeparator: \.isWhitespace)
        guard parts.count > 1, let first = parts.first, let initial = first.first else { return name }
        let given = first.contains(".") ? String(first) : "\(initial)."
        return given + " " + parts.dropFirst().joined(separator: " ")
    }

    static func rows(_ feed: NBALeaders?, columns: [LabLeaderColumn], sort: String, ascending: Bool, limit: Int?) -> [LabLeaderRow] {
        let keys = Set(columns.map(\.id))
        var players: [String: LabLeaderRow] = [:]
        for identity in feed?.profilePlayers ?? [] {
            let key = "\(identity.teamID):\(identity.id)"
            players[key] = LabLeaderRow(athleteID: identity.id, teamID: identity.teamID, name: identity.name, stats: [:])
        }
        for category in feed?.categories ?? [] where keys.contains(category.id) {
            for stat in category.leaders {
                // A traded player's team stints must never be mixed across columns.
                let key = "\(stat.teamID):\(stat.id)"
                var row = players[key] ?? LabLeaderRow(athleteID: stat.id, teamID: stat.teamID, name: stat.name, stats: [:])
                row.stats[category.id] = stat
                players[key] = row
            }
        }
        let sorted = ordered(Array(players.values), sort: sort, ascending: ascending)
        return limit.map { Array(sorted.prefix($0)) } ?? sorted
    }

    /// Roster membership is independent of statistical activity. Team/stint keys
    /// prevent another team's reported totals being attached to a roster member.
    static func allPlayerRows(_ feed: NBALeaders?, roster: [LabRosterEntry], columns: [LabLeaderColumn],
                              sort: String, ascending: Bool) -> [LabLeaderRow] {
        let stats = Dictionary(uniqueKeysWithValues: rows(feed, columns: columns, sort: "name", ascending: true, limit: nil).map { ($0.id, $0.stats) })
        let players = roster.map { player in
            let selection = player.selection
            let key = "\(player.teamID):\(selection.athleteID)"
            return LabLeaderRow(athleteID: selection.athleteID, teamID: player.teamID, name: player.name,
                                stats: stats[key] ?? [:], jersey: player.jersey)
        }
        return ordered(players, sort: sort, ascending: ascending)
    }

    static func jerseyNumber(_ value: String?) -> Int? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value.allSatisfy(\.isNumber), let number = Int(value) else { return nil }
        return number
    }

    static func ordered(_ players: [LabLeaderRow], sort: String, ascending: Bool) -> [LabLeaderRow] {
        players.sorted { lhs, rhs in
            if sort == "name", lhs.name != rhs.name { return ascending ? lhs.name < rhs.name : lhs.name > rhs.name }
            if sort == "jersey" {
                let left = jerseyNumber(lhs.jersey), right = jerseyNumber(rhs.jersey)
                if let left, let right, left != right { return ascending ? left < right : left > right }
                if (left == nil) != (right == nil) { return left != nil }
                // Keep 0 and 00 distinct without treating either as a missing number.
                if left != nil, lhs.jersey != rhs.jersey { return ascending ? (lhs.jersey ?? "") < (rhs.jersey ?? "") : (lhs.jersey ?? "") > (rhs.jersey ?? "") }
            } else if sort != "name" {
                let left = lhs.stats[sort]?.value, right = rhs.stats[sort]?.value
                if let left, let right, left != right { return ascending ? left < right : left > right }
                if (left == nil) != (right == nil) { return left != nil }
            }
            return lhs.name == rhs.name ? lhs.id < rhs.id : lhs.name < rhs.name
        }
    }

    static func display(_ stat: NBALeader?) -> String {
        guard let stat else { return "—" }
        guard !stat.display.isEmpty else { return stat.value.formatted(.number.precision(.fractionLength(0...3))) }
        let parts = stat.display.replacingOccurrences(of: ",", with: "").split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let integer = Int(parts[0]), integer >= 1_000,
              parts.count == 1 || (!parts[1].isEmpty && parts[1].allSatisfy(\.isNumber)) else { return stat.display }
        let grouped = integer.formatted(.number.locale(Locale(identifier: "en_US")))
        return parts.count == 2 ? "\(grouped).\(parts[1])" : grouped
    }
}
