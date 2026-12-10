import Foundation

nonisolated enum BDLParse {
    // Stable app/ESPN registry IDs are distinct from BALLDONTLIE IDs.
    static let teamIDs: [Int: String] = [1: "1", 2: "2", 3: "17", 4: "30", 5: "4", 6: "5", 7: "6", 8: "7", 9: "8", 10: "9", 11: "10", 12: "11", 13: "12", 14: "13", 15: "29", 16: "14", 17: "15", 18: "16", 19: "3", 20: "18", 21: "25", 22: "19", 23: "20", 24: "21", 25: "22", 26: "23", 27: "24", 28: "28", 29: "26", 30: "27"]
    static func teamID(_ team: NBAJSON) throws -> String {
        guard let number = team["id"].number, let id = teamIDs[Int(number)] else { throw BDLError.invalidResponse }
        return id
    }
    static func season(_ date: Date = .now) -> Int {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!
        let year = c.component(.year, from: date)
        return c.component(.month, from: date) >= 10 ? year : year - 1
    }
    static func seasonLabel(_ year: Int) -> String { "\(year)–\(String(year + 1).suffix(2))" }
    static func day(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
    static func game(_ row: NBAJSON) throws -> NBAGame {
        guard let date = NBAParse.date(row["datetime"].string), !row["id"].string.isEmpty else { throw BDLError.invalidResponse }
        let state = row["postponed"].bool ? "postponed" : row["status_state"].string
        let final = state == "final"
        let live = state == "in_progress"
        let period = Int(row["period"].number ?? 0)
        func side(_ key: String) throws -> NBASide {
            let team = row[key + "_team"], id = try teamID(team)
            var quarters: [Int] = []
            if final || live {
                for i in 1...4 where final || i <= period {
                    guard let score = row[key + "_q\(i)"].number else { break }
                    quarters.append(Int(score))
                }
                for i in 1...3 {
                    if let score = row[key + "_ot\(i)"].number { quarters.append(Int(score)) }
                }
            }
            return NBASide(teamID: id, abbreviation: NBATeam.find(id)?.abbreviation ?? team["abbreviation"].string,
                           name: NBATeam.find(id)?.fullName ?? team["full_name"].string,
                           score: final || live ? row[key + "_team_score"].number.map(Int.init) : nil, quarters: quarters)
        }
        let detail = live
            ? liveStatus(period: period, time: row["time"].string, status: row["status"].string)
            : row["status"].string
        return NBAGame(id: "bdl-" + row["id"].string, date: date, home: try side("home"), away: try side("visitor"),
                       state: final ? "post" : live ? "in" : state == "scheduled" || state.isEmpty ? "pre" : state, status: detail, completed: final, venue: "", broadcast: "")
    }

    static func periodLabel(_ period: Int) -> String? {
        guard period > 0 else { return nil }
        if period <= 4 { return "Q\(period)" }
        return period == 5 ? "OT" : "\(period - 4)OT"
    }

    static func liveStatus(period: Int, time: String, status: String) -> String {
        let trimmedTime = time.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedStatus = status.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerTime = trimmedTime.lowercased()
        let lowerStatus = trimmedStatus.lowercased()

        if lowerTime == "halftime" || lowerTime == "half" {
            return "Halftime"
        }
        if (lowerStatus == "halftime" || lowerStatus == "half")
            && (trimmedTime.isEmpty || normalizedClock(trimmedTime) == "0:00" || normalizedClock(trimmedTime) == "0.0") {
            return "Halftime"
        }

        if let endLabel = endOfPeriodLabel(from: trimmedTime, period: period) {
            return endLabel
        }
        if trimmedTime.isEmpty, let endLabel = endOfPeriodLabel(from: trimmedStatus, period: period) {
            return endLabel
        }

        let periodTag = periodLabel(period) ?? periodFromText(trimmedStatus) ?? periodFromText(trimmedTime)

        if let clock = normalizedClock(trimmedTime) {
            if let periodTag { return "\(periodTag) \(clock)" }
            return clock
        }

        if !trimmedTime.isEmpty {
            if let clockMatch = trimmedTime.firstMatch(of: /\b(\d{1,2}:\d{2}|\d{1,2}\.\d)\b/),
               let clock = normalizedClock(String(clockMatch.1)) {
                let tag = periodFromText(trimmedTime) ?? periodTag
                if let tag { return "\(tag) \(clock)" }
                return clock
            }
            if let tag = periodFromText(trimmedTime) {
                return tag
            }
            return trimmedTime
        }

        if let periodTag { return periodTag }
        return trimmedStatus.isEmpty ? "Live" : trimmedStatus
    }

    private static func normalizedClock(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = trimmed.wholeMatch(of: /^(\d{1,2}):(\d{2})$/) {
            let minutes = Int(match.1) ?? 0
            return "\(minutes):\(match.2)"
        }
        if let match = trimmed.wholeMatch(of: /^(\d{1,2})\.(\d)$/) {
            let seconds = Int(match.1) ?? 0
            return "\(seconds).\(match.2)"
        }
        return nil
    }

    private static func periodFromText(_ text: String) -> String? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = s.firstMatch(of: /(?i)\b([2-9])OT\b/) { return "\(m.1)OT" }
        if let m = s.firstMatch(of: /(?i)\bOT([2-9])\b/) { return "\(m.1)OT" }
        if let m = s.firstMatch(of: /(?i)\b([2-9])(?:nd|rd|th)\s*OT\b/) { return "\(m.1)OT" }
        if s.firstMatch(of: /(?i)\b(?:1st\s*OT|OT1|OT)\b/) != nil { return "OT" }
        if let m = s.firstMatch(of: /(?i)\bQ([1-4])\b/) { return "Q\(m.1)" }
        if let m = s.firstMatch(of: /(?i)\b([1-4])(?:st|nd|rd|th)\s*(?:Qtr|Quarter|Q)\b/) { return "Q\(m.1)" }
        if let m = s.firstMatch(of: /(?i)\b([1-4])(?:st|nd|rd|th)\b/) { return "Q\(m.1)" }
        return nil
    }

    private static func endOfPeriodLabel(from text: String, period: Int) -> String? {
        guard text.localizedCaseInsensitiveContains("end") else { return nil }
        if let tag = periodFromText(text) { return "End \(tag)" }
        if let m = text.firstMatch(of: /(?i)\b([1-4])(?:st|nd|rd|th)\b/) { return "End Q\(m.1)" }
        if let tag = periodLabel(period) { return "End \(tag)" }
        return text
    }
    static func standings(_ rows: [NBAJSON]) throws -> [NBAStanding] {
        let standings = try rows.map { row in
            let id = try teamID(row["team"]), conference = row["team"]["conference"].string
            guard let wins = row["wins"].number, let losses = row["losses"].number,
                  let rank = row["conference_rank"].number else { throw BDLError.invalidResponse }
            let leader = rows.filter { $0["team"]["conference"].string == conference }
                .min { ($0["conference_rank"].number ?? 99) < ($1["conference_rank"].number ?? 99) }
            let gap = ((leader?["wins"].number ?? wins) - wins + losses - (leader?["losses"].number ?? losses)) / 2
            return NBAStanding(id: id, conference: conference, rank: Int(rank), wins: Int(wins), losses: Int(losses),
                pct: wins + losses > 0 ? String(format: "%.3f", wins / (wins + losses)) : "—",
                gamesBehind: gap == 0 ? "—" : String(format: "%.1f", gap), streak: "—", lastTen: "—", pointsFor: 0, pointsAgainst: 0)
        }
        guard standings.count == 30, Set(standings.map(\.id)).count == 30 else { throw BDLError.invalidResponse }
        return standings.sorted { $0.rank < $1.rank }
    }
    // Require a complete record match so stale/incomplete pages cannot invent a streak.
    static func withStreaks(_ standings: [NBAStanding], games: [NBAGame]) -> [NBAStanding] {
        let unique = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        return standings.map { row in
            let completed = unique.values.filter {
                $0.isFinal && ($0.home.teamID == row.id || $0.away.teamID == row.id)
            }.sorted { $0.date > $1.date }
            let wins = completed.filter { $0.won(row.id) == true }.count
            guard completed.count == row.wins + row.losses, wins == row.wins,
                  let won = completed.first?.won(row.id) else { return row }
            let count = completed.prefix { $0.won(row.id) == won }.count
            return NBAStanding(id: row.id, conference: row.conference, rank: row.rank,
                wins: row.wins, losses: row.losses, pct: row.pct, gamesBehind: row.gamesBehind,
                streak: "\(won ? "W" : "L")\(count)", lastTen: row.lastTen,
                pointsFor: row.pointsFor, pointsAgainst: row.pointsAgainst)
        }
    }
    static let fields: [(String, String, Bool)] = [
        ("pointsPerGame", "pts", false), ("assistsPerGame", "ast", false), ("reboundsPerGame", "reb", false),
        ("blocksPerGame", "blk", false), ("stealsPerGame", "stl", false), ("threePointersPerGame", "fg3m", false),
        ("avgOffensiveRebounds", "oreb", false), ("avgDefensiveRebounds", "dreb", false), ("avgTurnovers", "tov", false),
        ("avgFouls", "pf", false), ("fieldGoalPct", "fg_pct", true), ("threePointPct", "fg3_pct", true), ("freeThrowPct", "ft_pct", true),
        ("gamesPlayed", "gp", false), ("avgMinutes", "min", false)]
    static func leaders(_ averages: [NBAJSON], players: [NBAJSON], season: Int) throws -> NBALeaders {
        var teams: [String: String] = [:]
        for p in players {
            if let id = try? teamID(p["team"]) { teams[p["id"].string] = id }
        }
        var categories: [NBALeaderCategory] = []
        for (key, field, percent) in fields {
            var leaders: [NBALeader] = []
            for row in averages {
                let player = row["player"], id = player["id"].string
                // Multi-team averages cannot safely be attributed to the current team.
                guard row["stats"]["team_count"].number == 1,
                      let team = teams[id], let number = row["stats"][field].number, number.isFinite else { continue }
                let value = percent ? number * 100 : number
                let display = String(format: key == "gamesPlayed" ? "%.0f" : "%.1f", value)
                leaders.append(NBALeader(id: "bdl-" + id, name: player["first_name"].string + " " + player["last_name"].string,
                    teamID: team, display: display, value: value))
            }
            let spec = LabSport.nba.allLeaderCategories.first { $0.0 == key }
            let minutesOrGames = LabSport.nbaPlayingTimeColumns.first { $0.id == key }
            categories.append(NBALeaderCategory(id: key, label: spec?.2 ?? minutesOrGames?.label ?? key, abbreviation: spec?.1 ?? minutesOrGames?.short ?? key,
                leaders: leaders.sorted { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }))
        }
        guard !averages.isEmpty, categories.first?.leaders.isEmpty == false else { throw BDLError.invalidResponse }
        return NBALeaders(season: seasonLabel(season), categories: categories)
    }
    static func box(_ row: NBAJSON, lineups: [NBAJSON]) throws -> NBABoxScore {
        let game = try game(row)
        let teams = try ["home_team", "visitor_team"].map { key in
            let team = row[key], teamID = try teamID(team)
            let players = team["players"].array.map { p in
                let player = p["player"], playerID = player["id"].string
                let lineup = lineups.first { $0["game_id"].string == row["id"].string && $0["player"]["id"].string == playerID }
                var stats: [String: String] = [:]
                for (label, field) in [("PTS","pts"),("REB","reb"),("OREB","oreb"),("DREB","dreb"),("PF","pf"),
                                       ("AST","ast"),("STL","stl"),("BLK","blk"),("TO","turnover"),("MIN","min"),("+/-","plus_minus")] {
                    stats[label] = p[field].exists ? p[field].string : "—"
                }
                for (label, made, attempted) in [("FG","fgm","fga"),("3PT","fg3m","fg3a"),("FT","ftm","fta")] {
                    stats[label] = p[made].exists && p[attempted].exists ? p[made].string + "-" + p[attempted].string : "—"
                }
                return NBAPlayerLine(id: "bdl-" + playerID, name: player["first_name"].string + " " + player["last_name"].string,
                    position: player["position"].string, starter: lineup?["starter"].bool ?? false, didNotPlay: false, stats: stats,
                    participationKnown: lineup != nil)
            }
            // Team rebounds/turnovers are not reliably the sum of individual lines.
            // Omit optional comparisons instead of fabricating team totals.
            return NBABoxTeam(id: teamID, stats: [], players: players)
        }
        return NBABoxScore(game: game, teams: teams)
    }
}
