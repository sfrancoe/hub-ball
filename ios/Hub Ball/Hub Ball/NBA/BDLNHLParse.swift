import Foundation

nonisolated enum BDLNHLParse {
    static let teamIDs = Dictionary(uniqueKeysWithValues: LabSport.nhl.teams.compactMap { t in t.bdlID.map { ($0, t.id) } })
    static func providerID(_ appID: String) throws -> Int {
        guard let id = LabSport.nhl.team(appID)?.bdlID else { throw BDLError.invalidResponse }; return id
    }
    static func team(_ row: NBAJSON) throws -> NBATeam {
        guard let id = Int(row["id"].string), let appID = teamIDs[id], let team = LabSport.nhl.team(appID) else { throw BDLError.invalidResponse }
        return team
    }
    static func season(now: Date = .now) -> Int {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!
        return c.component(.year, from: now) - (c.component(.month, from: now) < 9 ? 1 : 0)
    }
    static func seasonLabel(_ year: Int) -> String { "\(year)–\(String(year + 1).suffix(2))" }
    static func game(_ row: NBAJSON, periods: [NBAJSON] = []) throws -> NBAGame {
        guard let id = Int(row["id"].string), id > 0,
              let date = NBAParse.date(row["start_time_utc"].string) else { throw BDLError.invalidResponse }
        let state = row["status_state"].string, final = state == "final", live = state == "in_progress"
        let period = Int(row["period"].string) ?? 0, postseason = row["postseason"].bool
        func side(_ key: String) throws -> NBASide {
            let t = try team(row[key + "_team"])
            let score = row[key + "_score"].number.map(Int.init)
            guard !final || score != nil else { throw BDLError.invalidResponse }
            let rows = try periods.filter { try team($0["team"]).id == t.id }
            let maxPeriod = rows.compactMap { Int($0["period"].string) }.max() ?? 0
            guard maxPeriod <= 20 else { throw BDLError.invalidResponse }
            var scores = Array(repeating: -1, count: maxPeriod), seen = Set<Int>()
            for r in rows {
                guard Int(r["game_id"].string) == id, let p = Int(r["period"].string), p > 0, seen.insert(p).inserted else { throw BDLError.invalidResponse }
                scores[p - 1] = r["goals"].number.map(Int.init) ?? -1
            }
            return NBASide(teamID: t.id, abbreviation: t.abbreviation, name: t.fullName, score: final || live || state == "suspended" ? score : nil, quarters: scores)
        }
        let home = try side("home"), away = try side("away")
        guard home.teamID != away.teamID else { throw BDLError.invalidResponse }
        let periodText = period < 4 ? "P\(period)" : period == 5 && !postseason ? "SO" : period == 4 ? "OT" : "OT\(period - 3)"
        let status: String
        if final { status = "Final" + (period > 3 ? " / \(periodText)" : "") }
        else if live { status = (period > 0 ? periodText : "In progress") + (row["in_intermission"].bool ? " · Intermission" : row["time_remaining"].string.isEmpty ? "" : " · " + row["time_remaining"].string) }
        else { status = ["scheduled":"Scheduled", "postponed":"Postponed", "canceled":"Canceled", "delayed":"Delayed", "suspended":"Suspended", "abandoned":"Abandoned"][state] ?? "Status unavailable" }
        return NBAGame(id: "bdl-nhl-\(id)", date: date, home: home, away: away, state: final ? "post" : live ? "in" : state,
                       status: status, completed: final || ["canceled", "abandoned"].contains(state), venue: row["venue"].string, broadcast: "")
    }
    static func standings(_ rows: [NBAJSON], season: Int) throws -> [NBAStanding] {
        guard rows.count == 32 else { throw BDLError.invalidResponse }
        let ordered = rows.sorted { a, b in
            for (key, ascending) in [("points", false), ("games_played", true), ("regulation_wins", false), ("regulation_plus_ot_wins", false), ("wins", false), ("goal_differential", false), ("goals_for", false)] {
                if let l = a[key].number, let r = b[key].number, l != r { return ascending ? l < r : l > r }
            }
            return a["team"]["full_name"].string < b["team"]["full_name"].string
        }
        var ranks: [String: Int] = [:], ids = Set<String>()
        return try ordered.map { row in
            let t = try team(row["team"])
            guard Int(row["season"].string) == season, ids.insert(t.id).inserted,
                  let wins = Int(row["wins"].string), let losses = Int(row["losses"].string), let ot = Int(row["ot_losses"].string),
                  let points = Int(row["points"].string), min(wins, losses, ot, points) >= 0 else { throw BDLError.invalidResponse }
            ranks[t.conference, default: 0] += 1
            return NBAStanding(id: t.id, conference: t.conference, rank: ranks[t.conference]!, wins: wins, losses: losses,
                               pct: row["points_pctg"].number.map { String(format: "%.3f", $0) } ?? "—", gamesBehind: "—",
                               streak: row["streak"].string.isEmpty ? "—" : row["streak"].string, lastTen: "—",
                               pointsFor: row["goals_for"].number ?? 0, pointsAgainst: row["goals_against"].number ?? 0,
                               overtimeLosses: String(ot), points: String(points))
        }
    }
    static func leaders(_ league: NHLPlayers.League, team: String? = nil, conference: String? = nil, season: Int) -> NBALeaders {
        let players = league.players.filter { p in
            (team == nil || p.teamIDs.contains(team!)) && (conference == nil || p.teamIDs.contains { LabSport.nhl.team($0)?.conference == conference })
        }
        return NBALeaders(season: seasonLabel(season), categories: NHLPlayerStat.allCases.map { stat in
            let leaders = players.compactMap { player -> NBALeader? in
                guard let value = league.stats[player.id]?.value(stat) else { return nil }
                return NBALeader(id: "bdl-nhl-\(player.id)", name: player.name, teamID: team ?? (player.teamIDs.count == 1 ? player.teamIDs[0] : player.teamIDs.isEmpty ? "—" : "MULTI"), display: stat.display(value), value: value)
            }.sorted { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }
            return NBALeaderCategory(id: stat.rawValue, label: stat.label, abbreviation: stat.title, leaders: leaders)
        })
    }
    static let skaterBox = [("G","Goals","goals"),("A","Assists","assists"),("PTS","Points","points"),("+/−","Plus/minus","plus_minus"),
        ("SOG","Shots on goal","shots_on_goal"),("PPG","Power-play goals","power_play_goals"),("PIM","Penalty minutes","penalty_minutes"),
        ("HIT","Hits","hits"),("BLK","Blocked shots","blocked_shots"),("FO%","Faceoff percentage","faceoff_winning_pctg"),
        ("TOI","Time on ice","time_on_ice"),("SHFT","Shifts","shifts"),("GV","Giveaways","giveaways"),("TK","Takeaways","takeaways")]
    static let goalieBox = [("SV","Saves","saves"),("SA","Shots against","shots_against"),("GA","Goals against","goals_against"),("SV%","Save percentage","save_pctg"),("TOI","Time on ice","time_on_ice")]
    static func box(_ game: NBAGame, rows: [NBAJSON], detail: NBAJSON) throws -> NBABoxScore {
        var teams: [NBABoxTeam] = []
        for side in [game.away, game.home] {
            var players: [NBAPlayerLine] = [], seen = Set<Int>()
            for row in rows {
                guard "bdl-nhl-" + row["game"]["id"].string == game.id else { throw BDLError.invalidResponse }
                let t = try team(row["team"])
                guard [game.home.teamID, game.away.teamID].contains(t.id) else { throw BDLError.invalidResponse }
                guard t.id == side.teamID else { continue }
                let player = try NHLPlayer(row["player"])
                guard seen.insert(player.id).inserted else { throw BDLError.invalidResponse }
                let goalie = row["position"].string == "G" || player.position == "G"
                var stats: [String: String] = [:]
                for (key, _, field) in goalie ? goalieBox : skaterBox {
                    if field == "time_on_ice" {
                        if !row[field].string.isEmpty { stats[key] = row[field].string }
                    } else if let n = row[field].number {
                        stats[key] = (key == "SV%" ? NHLPlayerStat.savePct : key == "FO%" ? .faceoff : .goals).display(n)
                    }
                }
                players.append(NBAPlayerLine(id: "bdl-nhl-\(player.id)", name: player.name, position: goalie ? "G" : player.position,
                                             starter: row["starter"].bool, didNotPlay: false, stats: stats, participationKnown: false))
            }
            let key = side.teamID == game.home.teamID ? "home" : "away"
            teams.append(NBABoxTeam(id: side.teamID, stats: [NBAStat(id: "shots", label: "Shots on goal", display: NHLPlayerStat.shots.display(detail[key + "_sog"].number), value: detail[key + "_sog"].number)], players: players))
        }
        return NBABoxScore(game: game, teams: teams)
    }
}
