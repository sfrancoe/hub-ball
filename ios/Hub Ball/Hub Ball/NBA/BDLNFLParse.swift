import Foundation

/// App IDs remain stable for saved selections, logos and public social snapshots.
/// Only this boundary translates BALLDONTLIE's independent NFL identifiers.
nonisolated enum BDLNFLParse {
    static let teamIDs: [Int: String] = Dictionary(uniqueKeysWithValues: LabSport.nfl.teams.compactMap { team in
        team.bdlID.map { ($0, team.id) }
    })
    static func providerID(_ appID: String) throws -> Int {
        guard let id = teamIDs.first(where: { $0.value == appID })?.key else { throw BDLError.invalidResponse }
        return id
    }
    static func team(_ row: NBAJSON) throws -> NBATeam {
        guard let id = Int(row["id"].string), let appID = teamIDs[id], let team = LabSport.nfl.team(appID),
              row["name"].string == team.name, row["conference"].string == team.conference else { throw BDLError.invalidResponse }
        return team
    }
    static func season(now: Date = .now) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let year = calendar.component(.year, from: now)
        return calendar.component(.month, from: now) < 3 ? year - 1 : year
    }
    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    static func game(_ row: NBAJSON) throws -> NBAGame {
        guard let id = Int(row["id"].string), id > 0, let date = NBAParse.date(row["date"].string) else { throw BDLError.invalidResponse }
        let lifecycle = row["status_state"].string
        let final = lifecycle == "final"
        let live = lifecycle == "in_progress"
        func side(_ key: String) throws -> NBASide {
            let team = try team(row[key])
            let score = row[key + "_score"].number.map(Int.init)
            if final && score == nil { throw BDLError.invalidResponse }
            // Keep missing periods in position; never shift Q3 into the Q2 column.
            let values = ["q1", "q2", "q3", "q4", "ot"].map { row[key + "_" + $0].number.map(Int.init) }
            let last = values.lastIndex { $0 != nil }
            let quarters = last.map { Array(values[...$0]).map { $0 ?? -1 } } ?? []
            return NBASide(teamID: team.id, abbreviation: team.abbreviation, name: team.fullName,
                           score: final || live || lifecycle == "suspended" ? score : nil, quarters: quarters)
        }
        let home = try side("home_team"), away = try side("visitor_team")
        guard home.teamID != away.teamID else { throw BDLError.invalidResponse }
        return NBAGame(id: "bdl-nfl-\(id)", date: date, home: home, away: away,
                       state: final ? "post" : live ? "in" : lifecycle,
                       status: row["status"].string, completed: final || ["canceled", "abandoned"].contains(lifecycle),
                       venue: row["venue"].string, broadcast: row["broadcast"].string,
                       nflWeek: Int(row["week"].string), nflSeasonType: Int(row["season_type"].string) ?? (row["postseason"].bool ? 3 : 2))
    }
    static func standings(_ rows: [NBAJSON], season: Int) throws -> [NBAStanding] {
        var result: [NBAStanding] = []
        for row in rows {
            let team = try team(row["team"])
            guard Int(row["season"].string) == season,
                  let wins = Int(row["wins"].string), let losses = Int(row["losses"].string), let ties = Int(row["ties"].string),
                  min(wins, losses, ties) >= 0 else { throw BDLError.invalidResponse }
            let total = wins + losses + ties
            let pct = total > 0 ? String(format: "%.3f", (Double(wins) + Double(ties) / 2) / Double(total)) : "—"
            let streak = Int(row["win_streak"].string)
            let leader = rows.filter { $0["team"]["conference"].string == team.conference }
                .min { (Int($0["playoff_seed"].string) ?? 99) < (Int($1["playoff_seed"].string) ?? 99) }
            let gap = leader.map { (Double($0["wins"].string) ?? 0) - Double(wins) + Double(losses) - (Double($0["losses"].string) ?? 0) }.map { $0 / 2 }
            let behind = gap.map { $0 == 0 ? "—" : String(format: "%.1f", $0) } ?? "—"
            result.append(NBAStanding(id: team.id, conference: team.conference, rank: Int(row["playoff_seed"].string) ?? 0,
                                      wins: wins, losses: losses, pct: pct, gamesBehind: behind,
                                      streak: streak.map { $0 == 0 ? "—" : "\($0 > 0 ? "W" : "L")\(abs($0))" } ?? "—",
                                      lastTen: "—", pointsFor: row["points_for"].number ?? 0,
                                      pointsAgainst: row["points_against"].number ?? 0, ties: String(ties)))
        }
        guard Set(result.map(\.id)).count == result.count, result.count == 32 else { throw BDLError.invalidResponse }
        return result.sorted { $0.conference == $1.conference ? $0.rank < $1.rank : $0.conference < $1.conference }
    }
    static let fields: [String: String] = Dictionary(uniqueKeysWithValues: NFLPlayerStat.allCases.map { ($0.leaderKey, $0.rawValue) })
        .merging(["passesDefended": "passes_defended"]) { _, new in new }
    static func passesDefended(_ rows: [NBAJSON], playerIDs: Set<String>, season: Int) throws -> [String: Double] {
        var totals: [String: Double] = [:], missing = Set<String>(), seen = Set<String>()
        for row in rows {
            let id = row["player"]["id"].string, game = row["game"]
            guard playerIDs.contains(id), Int(game["season"].string) == season, !game["id"].string.isEmpty else { throw BDLError.invalidResponse }
            guard game["status_state"].string == "final", !game["postseason"].bool else { continue }
            guard seen.insert(game["id"].string + ":" + id).inserted else { continue }
            if let value = row["passes_defended"].number { totals[id, default: 0] += value }
            else { missing.insert(id) }
        }
        for id in missing { totals.removeValue(forKey: id) }
        return totals
    }
    static func leaders(_ rows: [NBAJSON], teamID: String, season: Int, passesDefended: [String: Double]) throws -> NBALeaders {
        guard LabSport.nfl.team(teamID) != nil else { throw BDLError.invalidResponse }
        var seen = Set<String>()
        for row in rows {
            let id = row["player"]["id"].string
            guard !id.isEmpty, seen.insert(id).inserted, Int(row["season"].string) == season, !row["postseason"].bool else { throw BDLError.invalidResponse }
        }
        let categories = LabSport.nfl.allLeaderCategories.map { key, short, label in
            let players = rows.compactMap { row -> NBALeader? in
                let p = row["player"], id = p["id"].string
                let value = key == "passesDefended" ? passesDefended[id] : row[fields[key] ?? ""].number
                guard let value, value.isFinite else { return nil }
                return NBALeader(id: "bdl-nfl-" + id, name: p["first_name"].string + " " + p["last_name"].string,
                                 teamID: teamID, display: display(value), value: value)
            }.sorted { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }
            return NBALeaderCategory(id: key, label: label, abbreviation: short, leaders: players)
        }
        return NBALeaders(season: String(season), categories: categories)
    }
    static func display(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }
    static let boxColumns: [(String, String, String)] = [
        ("PASS", "Passing yards", "passing_yards"), ("P TD", "Passing touchdowns", "passing_touchdowns"),
        ("P INT", "Interceptions thrown", "passing_interceptions"), ("RUSH", "Rushing yards", "rushing_yards"),
        ("R TD", "Rushing touchdowns", "rushing_touchdowns"), ("REC", "Receiving yards", "receiving_yards"),
        ("CATCH", "Receptions", "receptions"), ("C TD", "Receiving touchdowns", "receiving_touchdowns"),
        ("TKL", "Total tackles", "total_tackles"), ("SOLO", "Solo tackles", "solo_tackles"),
        ("SACK", "Defensive sacks", "defensive_sacks"), ("INT", "Defensive interceptions", "defensive_interceptions"),
        ("PD", "Passes defended", "passes_defended"), ("FG", "Field goals made", "field_goals_made"),
        ("XP", "Extra points made", "extra_points_made"), ("PUNT", "Punt yards", "punt_yards")]
    static func box(_ game: NBAGame, rows: [NBAJSON], teamStats: [NBAJSON]) throws -> NBABoxScore {
        let expected = String(game.id.dropFirst("bdl-nfl-".count))
        var lines: [String: [NBAPlayerLine]] = [:], seen = Set<String>()
        for row in rows {
            let team = try team(row["team"]), p = row["player"], id = p["id"].string
            guard row["game"]["id"].string == expected, [game.home.teamID, game.away.teamID].contains(team.id), !id.isEmpty,
                  seen.insert(team.id + ":" + id).inserted else { throw BDLError.invalidResponse }
            var stats = Dictionary(uniqueKeysWithValues: boxColumns.compactMap { short, _, field in row[field].number.map { (short, display($0)) } })
            if let completions = row["passing_completions"].number, let attempts = row["passing_attempts"].number, attempts > 0 {
                stats["C/ATT"] = "\(display(completions))/\(display(attempts))"
            }
            lines[team.id, default: []].append(NBAPlayerLine(id: "bdl-nfl-" + id,
                name: p["first_name"].string + " " + p["last_name"].string, position: p["position_abbreviation"].string,
                starter: false, didNotPlay: false, stats: stats, participationKnown: false))
        }
        let comparisons = [("total_yards", "Total yards"), ("net_passing_yards", "Net passing yards"), ("rushing_yards", "Rushing yards"),
                           ("first_downs", "First downs"), ("turnovers", "Turnovers"), ("penalties", "Penalties"),
                           ("penalty_yards", "Penalty yards"), ("possession_time", "Possession"),
                           ("interceptions_thrown", "Interceptions thrown"), ("defensive_touchdowns", "Defensive touchdowns")]
        var summaries: [String: [NBAStat]] = [:]
        for row in teamStats {
            let team = try team(row["team"])
            guard row["game"]["id"].string == expected, [game.home.teamID, game.away.teamID].contains(team.id), summaries[team.id] == nil else { throw BDLError.invalidResponse }
            summaries[team.id] = comparisons.map { key, label in NBAStat(id: key, label: label, display: row[key].exists ? row[key].string : "—", value: row[key].number) }
            let playerRows = rows.filter { $0["team"]["id"].string == row["team"]["id"].string }
            // Count passing TDs once, even though the receiver also gets credit. Check
            // attempts against the team box so a missing passer or rusher cannot lower the total.
            func touchdowns(_ kind: String) -> Int? {
                let attemptsKey = kind + "_attempts"
                guard let expected = Int(row[attemptsKey].string) else { return nil }
                var attempts = 0, touchdowns = 0
                for player in playerRows {
                    if let volume = Int(player[attemptsKey].string) {
                        attempts += volume
                        if volume > 0 && !player[kind + "_touchdowns"].exists { return nil }
                    }
                    touchdowns += Int(player[kind + "_touchdowns"].string) ?? 0
                }
                return attempts == expected ? touchdowns : nil
            }
            if let pass = touchdowns("passing"), let rush = touchdowns("rushing") {
                summaries[team.id]?.append(NBAStat(id: "offensive_touchdowns", label: "Passing and rushing touchdowns",
                                                   display: String(pass + rush), value: Double(pass + rush)))
            }
        }
        return NBABoxScore(game: game, teams: [game.away, game.home].map { side in
            NBABoxTeam(id: side.teamID, stats: summaries[side.teamID] ?? [], players: (lines[side.teamID] ?? []).sorted { $0.name < $1.name })
        })
    }
}
