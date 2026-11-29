import Foundation

/// Keep saved selections, logos and social-list IDs stable across the data migration.
nonisolated enum BDLMLBParse {
    static let teamIDs = Dictionary(uniqueKeysWithValues: LabSport.mlb.teams.compactMap { team in team.bdlID.map { ($0, team.id) } })
    static func providerID(_ appID: String) throws -> Int {
        guard let id = LabSport.mlb.team(appID)?.bdlID else { throw BDLError.invalidResponse }
        return id
    }
    static func team(_ row: NBAJSON) throws -> NBATeam {
        guard let id = Int(row["id"].string), let appID = teamIDs[id], let team = LabSport.mlb.team(appID) else { throw BDLError.invalidResponse }
        let league = row["league"].string
        guard league.isEmpty || league == (team.conference == "AL" ? "American" : "National") else { throw BDLError.invalidResponse }
        return team
    }
    static func season(now: Date = .now) -> Int {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar.component(.year, from: now) - (calendar.component(.month, from: now) < 3 ? 1 : 0)
    }
    static func day(_ date: Date) -> String { BDLNFLParse.day(date) }
    static func game(_ row: NBAJSON) throws -> NBAGame {
        guard let id = Int(row["id"].string), id > 0, let date = NBAParse.date(row["date"].string) else { throw BDLError.invalidResponse }
        let state = row["status_state"].string, final = state == "final", live = state == "in_progress"
        func side(_ key: String) throws -> NBASide {
            let team = try team(row[key + "_team"]), data = row[key + "_team_data"]
            let runs = data["runs"].number.map(Int.init)
            if final && runs == nil { throw BDLError.invalidResponse }
            return NBASide(teamID: team.id, abbreviation: team.abbreviation, name: team.fullName,
                           score: final || live || state == "suspended" ? runs : nil,
                           quarters: data["inning_scores"].array.map { $0.number.map(Int.init) ?? -1 },
                           hits: data["hits"].number.flatMap(Int.init(exactly:)), errors: data["errors"].number.flatMap(Int.init(exactly:)))
        }
        let home = try side("home"), away = try side("away")
        guard home.teamID != away.teamID else { throw BDLError.invalidResponse }
        let period = Int(row["period"].string)
        let labels = ["scheduled": "Scheduled", "postponed": "Postponed", "canceled": "Canceled", "delayed": "Delayed", "suspended": "Suspended", "abandoned": "Abandoned", "unknown": "Status unavailable"]
        let status = final ? "Final" + ((period ?? 9) > 9 ? " / \(period!)" : "")
            : live ? "In progress" + (period.map { " · Inning \($0)" } ?? "") : labels[state] ?? "Status unavailable"
        return NBAGame(id: "bdl-mlb-\(id)", date: date, home: home, away: away, state: final ? "post" : live ? "in" : state,
                       status: status, completed: final || ["canceled", "abandoned"].contains(state), venue: row["venue"].string, broadcast: "")
    }
    static func standings(_ rows: [NBAJSON], season: Int) throws -> [NBAStanding] {
        let result = try rows.map { row -> NBAStanding in
            let team = try team(row["team"])
            guard Int(row["season"].string) == season, let w = Int(row["wins"].string), let l = Int(row["losses"].string), min(w, l) >= 0 else { throw BDLError.invalidResponse }
            let leagueRows = rows.filter { $0["team"]["league"].string == row["team"]["league"].string }
            // MLB playoff seeding includes division winners. Standings order is
            // the provider's league rank, or record order when that field is absent.
            let sorted = leagueRows.sorted {
                let lw = $0["wins"].number ?? 0, ll = $0["losses"].number ?? 0
                let rw = $1["wins"].number ?? 0, rl = $1["losses"].number ?? 0
                let lp = lw / max(1, lw + ll), rp = rw / max(1, rw + rl)
                return lp == rp ? lw > rw : lp > rp
            }
            let first = sorted.first
            let gap = first.map { (($0["wins"].number ?? 0) - Double(w) + Double(l) - ($0["losses"].number ?? 0)) / 2 }
            let streak = Int(row["streak"].string)
            return NBAStanding(id: team.id, conference: team.conference,
                               rank: Int(row["league_rank"].string) ?? ((sorted.firstIndex { $0["team"]["id"].string == row["team"]["id"].string } ?? 0) + 1),
                               wins: w, losses: l, pct: w + l > 0 ? String(format: "%.3f", Double(w) / Double(w + l)) : "—",
                               gamesBehind: gap.map { $0 == 0 ? "—" : String(format: "%.1f", $0) } ?? "—",
                               streak: streak.map { $0 == 0 ? "—" : "\($0 > 0 ? "W" : "L")\(abs($0))" } ?? "—",
                               lastTen: row["last_ten_games"].string.isEmpty ? "—" : row["last_ten_games"].string,
                               pointsFor: row["runs_scored"].number ?? row["points_for"].number ?? 0,
                               pointsAgainst: row["runs_allowed"].number ?? row["points_against"].number ?? 0)
        }
        guard result.count == 30, Set(result.map(\.id)).count == 30 else { throw BDLError.invalidResponse }
        return result.sorted { $0.conference == $1.conference ? $0.rank < $1.rank : $0.conference < $1.conference }
    }
    static func seasonTeam(_ row: NBAJSON) throws -> NBATeam {
        let name = row["team_name"].string
        guard let team = LabSport.mlb.teams.first(where: {
            [$0.name, $0.fullName].contains(name) || ($0.abbreviation == "ATH" && ["Athletics", "Oakland Athletics", "Oakland"].contains(name))
        }) else { throw BDLError.invalidResponse }
        return team
    }
    static func leaders(_ rows: [NBAJSON], teamID: String, season: Int) throws -> NBALeaders {
        guard let team = LabSport.mlb.team(teamID) else { throw BDLError.invalidResponse }
        var parsed: [(MLBPlayer, MLBSeasonLine)] = [], ids = Set<Int>()
        for row in rows {
            let player = try MLBPlayer(row["player"])
            guard Int(row["season"].string) == season, row["season_type"].string == "regular" || (row["season_type"].string.isEmpty && row["postseason"].exists && !row["postseason"].bool),
                  ids.insert(player.id).inserted else { throw BDLError.invalidResponse }
            // The nested player's team is their current assignment, not necessarily
            // the team this season row belongs to. The requested team and row label win.
            guard try seasonTeam(row).id == team.id else { throw BDLError.invalidResponse }
            parsed.append((player, MLBSeasonLine(row)))
        }
        return NBALeaders(season: String(season), categories: MLBPlayerStat.allCases.map { stat in
            let leaders = parsed.compactMap { player, line -> NBALeader? in
                guard let value = line.value(stat) else { return nil }
                return NBALeader(id: "bdl-mlb-\(player.id)", name: player.name, teamID: teamID, display: stat.display(value), value: value)
            }.sorted { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }
            return NBALeaderCategory(id: stat.rawValue, label: stat.label, abbreviation: stat.title, leaders: leaders)
        })
    }
    static let battingBox: [(String, String, String)] = [
        ("AB", "At bats", "at_bats"), ("R", "Runs", "runs"), ("H", "Hits", "hits"), ("RBI", "Runs batted in", "rbi"),
        ("HR", "Home runs", "hr"), ("2B", "Doubles", "doubles"), ("3B", "Triples", "triples"),
        ("BB", "Walks", "bb"), ("SO", "Strikeouts", "k"), ("SB", "Stolen bases", "stolen_bases")]
    static let pitchingBox: [(String, String, String)] = [
        ("IP", "Innings pitched", "ip"), ("H", "Hits allowed", "p_hits"), ("R", "Runs allowed", "p_runs"),
        ("ER", "Earned runs", "er"), ("BB", "Walks allowed", "p_bb"), ("SO", "Strikeouts", "p_k"),
        ("HR", "Home runs allowed", "p_hr"), ("PC", "Pitch count", "pitch_count"), ("STR", "Strikes", "strikes")]
    static func box(_ game: NBAGame, rows: [NBAJSON], detail: NBAJSON) throws -> NBABoxScore {
        var teams: [NBABoxTeam] = []
        for side in [game.away, game.home] {
            var players: [NBAPlayerLine] = [], seen = Set<String>()
            for row in rows {
                guard "bdl-mlb-" + row["game_id"].string == game.id else { throw BDLError.invalidResponse }
                let rowTeam = try team(row["team"])
                guard [game.away.teamID, game.home.teamID].contains(rowTeam.id) else { throw BDLError.invalidResponse }
                guard rowTeam.id == side.teamID else { continue }
                let player = try MLBPlayer(row["player"])
                guard seen.insert(String(player.id)).inserted else { throw BDLError.invalidResponse }
                var stats: [String: String] = [:]
                for (prefix, columns) in [("bat-", battingBox), ("pitch-", pitchingBox)] {
                    for (key, _, field) in columns {
                        if let value = row[field].number {
                            stats[prefix + key] = field == "ip" ? MLBPlayerStat.innings.display(value) : MLBPlayerStat.hits.display(value)
                        }
                    }
                }
                players.append(NBAPlayerLine(id: "bdl-mlb-\(player.id)", name: player.name, position: player.position,
                                             starter: false, didNotPlay: false, stats: stats, participationKnown: false))
            }
            let data = detail[side.teamID == game.home.teamID ? "home_team_data" : "away_team_data"]
            let stats = [("runs", "Runs"), ("hits", "Hits"), ("errors", "Errors")].map { key, label in
                NBAStat(id: key, label: label, display: MLBPlayerStat.hits.display(data[key].number), value: data[key].number)
            }
            teams.append(NBABoxTeam(id: side.teamID, stats: stats, players: players))
        }
        return NBABoxScore(game: game, teams: teams)
    }
}
