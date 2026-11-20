import Foundation

nonisolated struct NFLPlayer: Codable, Identifiable, Sendable {
    let id: Int
    let name: String
    let position: String
    let jersey: String
    let college: String
    let experience: String
    let age: Int?
    let height: String
    let weight: String

    init(_ row: NBAJSON) throws {
        guard let id = Int(row["id"].string), id > 0 else { throw BDLError.invalidResponse }
        let name = [row["first_name"].string, row["last_name"].string]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
        guard !name.isEmpty else { throw BDLError.invalidResponse }
        self.id = id; self.name = name
        position = row["position_abbreviation"].string.isEmpty ? row["position"].string : row["position_abbreviation"].string
        jersey = row["jersey_number"].string
        college = row["college"].string
        experience = row["experience"].string
        age = Int(row["age"].string).flatMap { (16...65).contains($0) ? $0 : nil }
        height = row["height"].string; weight = row["weight"].string
    }

    var biography: [(String, String)] {
        [("College", college), ("Age", age.map(String.init) ?? ""), ("Height", height),
         ("Weight", weight), ("Experience", experience)].filter { !$0.1.isEmpty }
    }
}

nonisolated enum NFLPlayerStat: String, CaseIterable, Identifiable, Sendable {
    case games = "games_played", passYards = "passing_yards", passTD = "passing_touchdowns", passINT = "passing_interceptions"
    case completions = "passing_completions", passAttempts = "passing_attempts", carries = "rushing_attempts", targets = "receiving_targets"
    case rushYards = "rushing_yards", rushTD = "rushing_touchdowns", catches = "receptions"
    case recYards = "receiving_yards", recTD = "receiving_touchdowns"
    case tackles = "total_tackles", solo = "solo_tackles", assists = "assist_tackles", sacks = "defensive_sacks"
    case interceptions = "defensive_interceptions", forced = "fumbles_forced", recovered = "fumbles_recovered"
    case fgMade = "field_goals_made", fgAttempts = "field_goal_attempts", fgPct = "field_goal_pct", punts, puntYards = "punt_yards"
    case kickReturns = "kick_returns", kickYards = "kick_return_yards", kickTD = "kick_return_touchdowns"
    case puntReturns = "punt_returner_returns", returnYards = "punt_returner_return_yards", returnTD = "punt_return_touchdowns"
    var id: String { rawValue }
    var leaderKey: String {
        switch self {
        case .games: "gamesPlayed"
        case .passYards: "passingYards"
        case .passTD: "passingTouchdowns"
        case .passINT: "passingInterceptions"
        case .completions: "passingCompletions"
        case .passAttempts: "passingAttempts"
        case .carries: "rushingAttempts"
        case .targets: "receivingTargets"
        case .rushYards: "rushingYards"
        case .rushTD: "rushingTouchdowns"
        case .catches: "receptions"
        case .recYards: "receivingYards"
        case .recTD: "receivingTouchdowns"
        case .tackles: "totalTackles"
        case .solo: "soloTackles"
        case .assists: "assistTackles"
        case .sacks: "sacks"
        case .interceptions: "interceptions"
        case .forced: "fumblesForced"
        case .recovered: "fumblesRecovered"
        case .fgMade: "fieldGoalsMade"
        case .fgAttempts: "fieldGoalAttempts"
        case .fgPct: "fieldGoalPct"
        case .punts: "punts"
        case .puntYards: "puntYards"
        case .kickReturns: "kickReturns"
        case .kickYards: "kickReturnYards"
        case .kickTD: "kickReturnTouchdowns"
        case .puntReturns: "puntReturns"
        case .returnYards: "puntReturnYards"
        case .returnTD: "puntReturnTouchdowns"
        }
    }
    var leaderColumn: LabLeaderColumn { .init(id: leaderKey, short: title, label: label) }
    var title: String {
        switch self {
        case .games: "GP"
        case .passYards: "PASS"
        case .passTD: "P TD"
        case .passINT: "P INT"
        case .completions: "CMP"
        case .passAttempts: "ATT"
        case .carries: "CAR"
        case .targets: "TGT"
        case .rushYards: "RUSH"
        case .rushTD: "R TD"
        case .catches: "REC"
        case .recYards: "R YDS"
        case .recTD: "C TD"
        case .tackles: "TKL"
        case .solo: "SOLO"
        case .assists: "AST"
        case .sacks: "SACK"
        case .interceptions: "INT"
        case .forced: "FF"
        case .recovered: "FR"
        case .fgMade: "FGM"
        case .fgAttempts: "FGA"
        case .fgPct: "FG%"
        case .punts: "PUNT"
        case .puntYards: "P YDS"
        case .kickReturns: "KR"
        case .kickYards: "K YDS"
        case .kickTD: "K TD"
        case .puntReturns: "PR"
        case .returnYards: "PR YD"
        case .returnTD: "PR TD"
        }
    }
    var label: String {
        switch self {
        case .games: "Games played"
        case .passYards: "Passing yards"
        case .passTD: "Passing touchdowns"
        case .passINT: "Interceptions thrown"
        case .completions: "Pass completions"
        case .passAttempts: "Pass attempts"
        case .carries: "Rushing attempts"
        case .targets: "Receiving targets"
        case .rushYards: "Rushing yards"
        case .rushTD: "Rushing touchdowns"
        case .catches: "Receptions"
        case .recYards: "Receiving yards"
        case .recTD: "Receiving touchdowns"
        case .tackles: "Total tackles"
        case .solo: "Solo tackles"
        case .assists: "Assisted tackles"
        case .sacks: "Defensive sacks"
        case .interceptions: "Defensive interceptions"
        case .forced: "Forced fumbles"
        case .recovered: "Recovered fumbles"
        case .fgMade: "Field goals made"
        case .fgAttempts: "Field goal attempts"
        case .fgPct: "Field goal percentage"
        case .punts: "Punts"
        case .puntYards: "Punt yards"
        case .kickReturns: "Kick returns"
        case .kickYards: "Kick return yards"
        case .kickTD: "Kick return touchdowns"
        case .puntReturns: "Punt returns"
        case .returnYards: "Punt return yards"
        case .returnTD: "Punt return touchdowns"
        }
    }
}

nonisolated enum NFLPlayerGroup: String, CaseIterable, Identifiable, Sendable {
    case passing = "Passing", rushing = "Rushing", receiving = "Receiving", defense = "Defense", kicking = "Kicking"
    var id: String { rawValue }
    var columns: [NFLPlayerStat] {
        switch self {
        case .passing: [.games, .passYards, .passTD, .passINT, .completions, .passAttempts]
        case .rushing: [.games, .rushYards, .rushTD, .carries]
        case .receiving: [.games, .catches, .recYards, .recTD, .targets]
        case .defense: [.games, .tackles, .solo, .assists, .sacks, .interceptions, .forced, .recovered]
        case .kicking: [.games, .fgMade, .fgAttempts, .fgPct, .punts, .puntYards, .kickReturns, .kickYards, .kickTD, .puntReturns, .returnYards, .returnTD]
        }
    }
    static func initial(position: String) -> Self {
        if ["K", "P", "PK", "KR", "PR", "LS"].contains(position) { return .kicking }
        if ["RB", "FB", "HB"].contains(position) { return .rushing }
        if ["WR", "TE"].contains(position) { return .receiving }
        if ["CB", "DB", "S", "FS", "SS", "LB", "ILB", "OLB", "MLB", "DL", "DT", "DE", "NT", "EDGE"].contains(position) { return .defense }
        return .passing
    }
    static func homeStats(_ side: LabLeaderSide) -> [NFLPlayerStat] {
        side == .offense
            ? [.games, .passYards, .passTD, .rushYards, .rushTD, .passINT,
               .completions, .passAttempts, .carries, .catches, .recYards, .recTD, .targets]
            : Self.defense.columns
    }
}

nonisolated struct NFLSeasonLine: Codable, Sendable {
    private var values: [String: Double]
    var teams: [String]? = nil
    var teamLabel: String { teams?.isEmpty == false ? teams!.joined(separator: "/") : "—" }
    init(_ row: NBAJSON) {
        values = Dictionary(uniqueKeysWithValues: NFLPlayerStat.allCases.compactMap { stat in
            row[stat.rawValue].number.flatMap { $0.isFinite ? (stat.rawValue, $0) : nil }
        })
    }
    func value(_ stat: NFLPlayerStat) -> Double? {
        if stat == .fgPct, let made = values[NFLPlayerStat.fgMade.rawValue], let attempts = values[NFLPlayerStat.fgAttempts.rawValue] {
            return attempts > 0 ? made / attempts * 100 : nil
        }
        return values[stat.rawValue]
    }
    func display(_ stat: NFLPlayerStat) -> String {
        guard let value = value(stat) else { return "—" }
        return value.formatted(.number.precision(.fractionLength(stat == .fgPct ? 1...1 : 0...1)))
    }
    static func historicalTeams(_ rows: [NBAJSON], player: Int, season: Int, phase: BDLCareerPhase) throws -> [String] {
        var teams = Set<String>()
        for row in rows {
            guard Int(row["player"]["id"].string) == player,
                  Int(row["game"]["season"].string) == season,
                  row["game"]["postseason"].exists,
                  row["game"]["postseason"].bool == (phase == .playoffs) else { throw BDLError.invalidResponse }
            let code = row["team"]["abbreviation"].string.uppercased()
            guard (2...3).contains(code.count), code.utf8.allSatisfy({ (65...90).contains($0) }) else { throw BDLError.invalidResponse }
            let threeLetter = ["NE": "NWE", "NO": "NOR", "GB": "GNB", "TB": "TAM", "SF": "SFO", "KC": "KAN", "LV": "LVR", "LA": "LAR", "SD": "SDG"]
            teams.insert(threeLetter[code] ?? code)
        }
        return teams.sorted()
    }
    static func total(_ lines: [Self]) -> Self? {
        guard var total = lines.first else { return nil }
        // A missing season value makes its career sum unknown, never an invented zero.
        total.teams = nil
        total.values = Dictionary(uniqueKeysWithValues: NFLPlayerStat.allCases.filter { $0 != .fgPct }.compactMap { stat in
            let values = lines.compactMap { $0.values[stat.rawValue] }
            guard values.count == lines.count else { return nil }
            return (stat.rawValue, values.reduce(0, +))
        })
        return total
    }
}

nonisolated enum NFLPlayerTable {
    static func ordered<T>(_ rows: [T], sort: String, ascending: Bool,
                           name: (T) -> String, id: (T) -> Int, line: (T) -> NFLSeasonLine?) -> [T] {
        rows.sorted { lhs, rhs in
            if let stat = NFLPlayerStat(rawValue: sort) {
                let left = line(lhs)?.value(stat), right = line(rhs)?.value(stat)
                if let left, let right, left != right { return ascending ? left < right : left > right }
                if (left == nil) != (right == nil) { return left != nil }
            }
            let names = name(lhs).localizedStandardCompare(name(rhs))
            if names != .orderedSame { return (sort == "name" || sort == "season") && !ascending ? names == .orderedDescending : names == .orderedAscending }
            return id(lhs) < id(rhs)
        }
    }
}

nonisolated struct NFLCareerSnapshot: Codable, Sendable {
    var seasons: [Int: NFLSeasonLine]
    var checkedSeasons: Set<Int>
    var updated: Date
    var latestCheckedSeason: Int
    var validity: LabStatsValidity? = nil
    var complete: Bool { latestCheckedSeason >= 2002 && Set(2002...latestCheckedSeason).isSubset(of: checkedSeasons) }
    var total: NFLSeasonLine? { complete ? NFLSeasonLine.total(Array(seasons.values)) : nil }
}

actor NFLPlayers {
    static let forLab = NFLPlayers(client: .forNFL)
    let client: BDLClient
    let directory: URL?
    let year: Int
    init(client: BDLClient = .shared, directory: URL? = nil, season: Int = BDLNFLParse.season()) {
        self.client = client; self.directory = directory; year = season
    }
    func player(_ id: Int, force: Bool = false) async throws -> NFLPlayer {
        guard id > 0 else { throw BDLError.invalidResponse }
        let response = try await client.request("/nfl/v1/players/\(id)", ttl: 86400, force: force, cancelWithCaller: true)
        let row = try response.json["data"]
        try Task.checkCancellation()
        let player = try NFLPlayer(row)
        guard player.id == id else { throw BDLError.invalidResponse }
        return player
    }

    static func rosterRoute(_ team: String) throws -> String {
        "/nfl/v1/players/active?team_ids[]=\(try BDLNFLParse.providerID(team))&per_page=100"
    }
    func statsRoute(team: String? = nil, player: Int? = nil, season: Int, phase: BDLCareerPhase = .regular) throws -> String {
        var route = "/nfl/v1/season_stats?season=\(season)&season_types[]=\(phase == .regular ? 2 : 3)&per_page=100"
        if let team { route += "&team_id=\(try BDLNFLParse.providerID(team))" }
        if let player { guard player > 0 else { throw BDLError.invalidResponse }; route += "&player_ids[]=\(player)" }
        return route
    }
    private func parseRoster(_ rows: [NBAJSON], team: String) throws -> [NFLPlayer] {
        let expected = try BDLNFLParse.providerID(team)
        var players: [Int: NFLPlayer] = [:]
        for row in rows {
            guard Int(row["team"]["id"].string) == expected else { throw BDLError.invalidResponse }
            let player = try NFLPlayer(row)
            players[player.id] = player
        }
        return players.values.sorted { $0.name == $1.name ? $0.id < $1.id : $0.name < $1.name }
    }
    private func parseStats(_ rows: [NBAJSON], season: Int, phase: BDLCareerPhase, player: Int? = nil) throws -> [Int: NFLSeasonLine] {
        var result: [Int: NFLSeasonLine] = [:]
        for row in rows {
            guard let id = Int(row["player"]["id"].string), id > 0, player == nil || id == player,
                  Int(row["season"].string) == season, row["postseason"].exists,
                  row["postseason"].bool == (phase == .playoffs), result[id] == nil else { throw BDLError.invalidResponse }
            result[id] = NFLSeasonLine(row)
        }
        return result
    }
    func cachedRoster(team: String) async throws -> (players: [NFLPlayer], date: Date, validity: LabStatsValidity?)? {
        guard let response = try await client.cachedPages(Self.rosterRoute(team), maxAge: 7 * 86400) else { return nil }
        return (try parseRoster(response.rows, team: team), response.date, response.validity)
    }
    func roster(team: String, force: Bool) async throws -> (players: [NFLPlayer], date: Date, validity: LabStatsValidity?) {
        let response = try await client.pages(Self.rosterRoute(team), ttl: 86400, force: force, cancelWithCaller: true)
        return (try parseRoster(response.rows, team: team), response.date, response.validity)
    }
    func cachedStats(team: String) async throws -> (stats: [Int: NFLSeasonLine], date: Date, validity: LabStatsValidity?)? {
        guard let response = try await client.cachedPages(statsRoute(team: team, season: year), maxAge: 7 * 86400) else { return nil }
        return (try parseStats(response.rows, season: year, phase: .regular), response.date, response.validity)
    }
    func stats(team: String, force: Bool) async throws -> (stats: [Int: NFLSeasonLine], date: Date, validity: LabStatsValidity?) {
        let response = try await client.pages(statsRoute(team: team, season: year), ttl: 3600, force: force, cancelWithCaller: true)
        return (try parseStats(response.rows, season: year, phase: .regular), response.date, response.validity)
    }
    private func cache(_ id: Int, _ phase: BDLCareerPhase, progress: Bool = false) -> NBAFileCache {
        NBAFileCache(name: client.cacheName("nba-nfl-bdl-career\(progress ? "-progress" : "")-v2-\(id)-\(phase.rawValue).json"), directory: directory)
    }
    func saved(_ id: Int, phase: BDLCareerPhase) async -> NFLCareerSnapshot? {
        guard let data = await cache(id, phase).read(), let saved = try? JSONDecoder().decode(NFLCareerSnapshot.self, from: data),
              saved.complete, client.sharedCacheNamespace == nil || saved.validity?.isUsable(at: .now) == true, saved.latestCheckedSeason <= year,
              (client.sharedCacheNamespace != nil || (0..<(30 * 86400)).contains(Date().timeIntervalSince(saved.updated))) else { return nil }
        return saved
    }
    func career(_ id: Int, phase: BDLCareerPhase, force: Bool,
                progress: @Sendable (NFLCareerSnapshot) async -> Void) async throws -> NFLCareerSnapshot {
        if client.sharedCacheNamespace != nil {
            let response = try await client.sharedCareer(player: id, sport: .nfl, phase: phase, force: force)
            let raw = try response.json["data"].array[0], years = raw["checkedYears"].array.compactMap { Int($0.string) }
            guard Set(years) == Set(2002...year), years.count == year - 2001, raw["latestCheckedSeason"].number == Double(year),
                  raw["seasons"].array.count == years.count, let validity = response.validity else { throw LabStatsError.unavailable }
            var result = NFLCareerSnapshot(seasons: [:], checkedSeasons: Set(years), updated: response.date, latestCheckedSeason: year, validity: validity)
            var seen = Set<Int>()
            for season in raw["seasons"].array {
                guard let y = Int(season["year"].string), Set(years).contains(y), seen.insert(y).inserted else { throw LabStatsError.unavailable }
                let values = try parseStats(season["rows"].array, season: y, phase: phase, player: id)
                result.seasons[y] = values[id]
                if var line = result.seasons[y] {
                    line.teams = try NFLSeasonLine.historicalTeams(season["games"].array, player: id, season: y, phase: phase)
                    result.seasons[y] = line
                }
            }
            await cache(id, phase).write(try JSONEncoder().encode(result))
            return result
        }
        guard id > 0, year >= 2002 else { throw BDLError.invalidResponse }
        let baseline = await saved(id, phase: phase)
        var result = NFLCareerSnapshot(seasons: [:], checkedSeasons: [], updated: .now, latestCheckedSeason: year)
        if !force, let baseline {
            result.seasons = baseline.seasons.filter { $0.key < baseline.latestCheckedSeason }
            result.checkedSeasons = baseline.checkedSeasons.filter { $0 < baseline.latestCheckedSeason }
        }
        if !force, let data = await cache(id, phase, progress: true).read(),
           let pending = try? JSONDecoder().decode(NFLCareerSnapshot.self, from: data), pending.latestCheckedSeason == year,
           pending.updated >= (baseline?.updated ?? .distantPast),
           (0..<(7 * 86400)).contains(Date().timeIntervalSince(pending.updated)) { result = pending }
        await progress(result)
        for season in stride(from: year, through: 2002, by: -1) where !result.checkedSeasons.contains(season) {
            try Task.checkCancellation()
            let response = try await client.pages(statsRoute(player: id, season: season, phase: phase), ttl: 86400,
                                                  force: force, cancelWithCaller: true)
            let stats = try parseStats(response.rows, season: season, phase: phase, player: id)
            try Task.checkCancellation()
            result.seasons[season] = stats[id]
            if var line = stats[id] {
                do {
                    let route = "/nfl/v1/stats?player_ids[]=\(id)&seasons[]=\(season)&season_types[]=\(phase == .regular ? 2 : 3)&per_page=100"
                    let history = try await client.pages(route, ttl: 86400, force: force, cancelWithCaller: true)
                    line.teams = try NFLSeasonLine.historicalTeams(history.rows, player: id, season: season, phase: phase)
                } catch is CancellationError { throw CancellationError() }
                catch { /* Season totals remain usable when historical teams are unavailable. */ }
                result.seasons[season] = line
            }
            result.checkedSeasons.insert(season)
            result.updated = min(result.updated, response.date)
            await cache(id, phase, progress: true).write(try JSONEncoder().encode(result))
            await progress(result)
        }
        try Task.checkCancellation()
        await cache(id, phase).write(try JSONEncoder().encode(result))
        await cache(id, phase, progress: true).remove()
        return result
    }
}
