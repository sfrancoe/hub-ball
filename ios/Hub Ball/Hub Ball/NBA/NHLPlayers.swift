import Foundation

nonisolated struct NHLPlayer: Codable, Identifiable, Sendable {
    let id: Int
    let name: String
    let position: String
    let jersey: String
    let facts: [String: String]
    let teamIDs: [String]
    init(_ row: NBAJSON, season: Int? = nil) throws {
        guard let id = Int(row["id"].string), id > 0 else { throw BDLError.invalidResponse }
        let name = row["full_name"].string.isEmpty ? [row["first_name"].string, row["last_name"].string].filter { !$0.isEmpty }.joined(separator: " ") : row["full_name"].string
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BDLError.invalidResponse }
        self.id = id; self.name = name; position = row["position_code"].string; jersey = row["sweater_number"].string
        var facts: [String: String] = [:]
        for (label, key) in [("Born", "birth_date"), ("Birthplace", "birth_place"), ("Shoots / Catches", "shoots_catches")] {
            if !row[key].string.isEmpty { facts[label] = row[key].string }
        }
        if let inches = Int(row["height_in_inches"].string) { facts["Height"] = "\(inches / 12)′ \(inches % 12)″" }
        if let weight = Int(row["weight_in_pounds"].string) { facts["Weight"] = "\(weight) lb" }
        self.facts = facts
        teamIDs = Array(Set(try row["teams"].array.filter { season == nil || Int($0["season"].string) == season }.map { try BDLNHLParse.team($0).id })).sorted()
    }
    var biography: [(String, String)] { ["Born", "Birthplace", "Height", "Weight", "Shoots / Catches"].compactMap { key in facts[key].map { (key, $0) } } }
}

nonisolated enum NHLPlayerStat: String, CaseIterable, Identifiable, Sendable {
    case games = "games_played"
    case points = "points"
    case goals = "goals"
    case assists = "assists"
    case plusMinus = "plus_minus"
    case shots = "shots"
    case shooting = "shooting_pct"
    case powerGoals = "power_play_goals"
    case powerPoints = "power_play_points"
    case shortGoals = "short_handed_goals"
    case shortPoints = "short_handed_points"
    case evenGoals = "even_strength_goals"
    case evenPoints = "even_strength_points"
    case winningGoals = "game_winning_goals"
    case overtimeGoals = "overtime_goals"
    case penalty = "penalty_minutes"
    case faceoff = "faceoff_win_pct"
    case icePerGame = "time_on_ice_per_game"
    case pointsPerGame = "points_per_game"
    case goalieGames = "goalie_games_played"
    case starts = "games_started"
    case wins = "wins"
    case losses = "losses"
    case otLosses = "ot_losses"
    case savePct = "save_pct"
    case gaa = "goals_against_average"
    case saves = "saves"
    case shotsAgainst = "shots_against"
    case goalsAgainst = "goals_against"
    case shutouts = "shutouts"
    case ice = "time_on_ice"
    var id: String { rawValue }
    var apiKey: String { self == .goalieGames ? "games_played" : rawValue }
    var leaderColumn: LabLeaderColumn { .init(id: rawValue, short: title, label: label) }
    var title: String {
        switch self {
        case .games: "GP"
        case .points: "PTS"
        case .goals: "G"
        case .assists: "A"
        case .plusMinus: "+/−"
        case .shots: "SOG"
        case .shooting: "SH%"
        case .powerGoals: "PPG"
        case .powerPoints: "PPP"
        case .shortGoals: "SHG"
        case .shortPoints: "SHP"
        case .evenGoals: "EVG"
        case .evenPoints: "EVP"
        case .winningGoals: "GWG"
        case .overtimeGoals: "OTG"
        case .penalty: "PIM"
        case .faceoff: "FO%"
        case .icePerGame: "TOI/G"
        case .pointsPerGame: "P/G"
        case .goalieGames: "GP"
        case .starts: "GS"
        case .wins: "W"
        case .losses: "L"
        case .otLosses: "OTL"
        case .savePct: "SV%"
        case .gaa: "GAA"
        case .saves: "SV"
        case .shotsAgainst: "SA"
        case .goalsAgainst: "GA"
        case .shutouts: "SO"
        case .ice: "TOI"
        }
    }
    var label: String {
        switch self {
        case .games: "Games played"
        case .points: "Points"
        case .goals: "Goals"
        case .assists: "Assists"
        case .plusMinus: "Plus/minus"
        case .shots: "Shots on goal"
        case .shooting: "Shooting percentage"
        case .powerGoals: "Power-play goals"
        case .powerPoints: "Power-play points"
        case .shortGoals: "Short-handed goals"
        case .shortPoints: "Short-handed points"
        case .evenGoals: "Even-strength goals"
        case .evenPoints: "Even-strength points"
        case .winningGoals: "Game-winning goals"
        case .overtimeGoals: "Overtime goals"
        case .penalty: "Penalty minutes"
        case .faceoff: "Faceoff win percentage"
        case .icePerGame: "Ice time per game"
        case .pointsPerGame: "Points per game"
        case .goalieGames: "Goalie games played"
        case .starts: "Games started"
        case .wins: "Wins"
        case .losses: "Losses"
        case .otLosses: "Overtime losses"
        case .savePct: "Save percentage"
        case .gaa: "Goals against average"
        case .saves: "Saves"
        case .shotsAgainst: "Shots against"
        case .goalsAgainst: "Goals against"
        case .shutouts: "Shutouts"
        case .ice: "Total ice time"
        }
    }
    var isRate: Bool { [.shooting, .faceoff, .icePerGame, .pointsPerGame, .savePct, .gaa].contains(self) }
    func display(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if self == .ice || self == .icePerGame {
            guard value >= 0, value < 100_000_000 else { return "—" }
            let seconds = Int(value.rounded()); return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
        }
        if self == .savePct { return String(format: "%.3f", value).replacingOccurrences(of: "^0\\.", with: ".", options: .regularExpression) }
        if self == .shooting || self == .faceoff { return String(format: "%.1f", value * 100) }
        let decimals = self == .gaa || self == .pointsPerGame ? 2 : 0
        return value.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(decimals)))
    }
}

nonisolated enum NHLPlayerGroup: String, CaseIterable, Identifiable, Sendable {
    case skaters = "Skaters", goalies = "Goalies"
    var id: String { rawValue }
    var columns: [NHLPlayerStat] {
        self == .skaters ? [.games, .points, .goals, .assists, .plusMinus, .shots, .shooting, .powerGoals, .powerPoints, .shortGoals, .shortPoints, .evenGoals, .evenPoints, .winningGoals, .overtimeGoals, .penalty, .faceoff, .icePerGame, .pointsPerGame]
            : [.goalieGames, .starts, .wins, .losses, .otLosses, .savePct, .gaa, .saves, .shotsAgainst, .goalsAgainst, .shutouts, .ice]
    }
    static func initial(position: String) -> Self { position == "G" ? .goalies : .skaters }
}

nonisolated struct NHLSeasonLine: Codable, Sendable {
    let values: [String: Double]
    init(values: [String: Double]) { self.values = values }
    init(_ rows: [NBAJSON], goalie: Bool) throws {
        var raw: [String: Double] = [:]
        for row in rows {
            let name = row["name"].string
            guard !name.isEmpty, raw[name] == nil else { throw BDLError.invalidResponse }
            if let n = row["value"].number, n.isFinite { raw[name] = n }
        }
        values = Dictionary(uniqueKeysWithValues: (goalie ? NHLPlayerGroup.goalies : .skaters).columns.compactMap { stat in raw[stat.apiKey].map { (stat.rawValue, $0) } })
    }
    func value(_ stat: NHLPlayerStat) -> Double? { values[stat.rawValue] }
    func display(_ stat: NHLPlayerStat) -> String { stat.display(value(stat)) }
    static func total(_ lines: [Self]) -> Self? {
        guard !lines.isEmpty else { return nil }
        var values: [String: Double] = [:]
        for stat in NHLPlayerStat.allCases where !stat.isRate {
            let found = lines.compactMap { $0.value(stat) }
            if found.count == lines.count { values[stat.rawValue] = found.reduce(0, +) }
        }
        func ratio(_ stat: NHLPlayerStat, _ a: NHLPlayerStat, _ b: NHLPlayerStat, scale: Double = 1) {
            if let n = values[a.rawValue], let d = values[b.rawValue], d > 0 { values[stat.rawValue] = n / d * scale }
        }
        ratio(.shooting, .goals, .shots); ratio(.pointsPerGame, .points, .games)
        ratio(.savePct, .saves, .shotsAgainst); ratio(.gaa, .goalsAgainst, .ice, scale: 3600)
        // No career faceoff percentage or skater TOI/G from rounded seasonal rates.
        return Self(values: values)
    }
}
nonisolated enum NHLPlayerTable {
    static func ordered<T>(_ rows: [T], sort: String, ascending: Bool,
                           name: (T) -> String, id: (T) -> Int, line: (T) -> NHLSeasonLine?) -> [T] {
        rows.sorted { lhs, rhs in
            if let stat = NHLPlayerStat(rawValue: sort) {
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


nonisolated struct NHLCareerSnapshot: Codable, Sendable {
    var seasons: [Int: NHLSeasonLine]
    var checkedSeasons: Set<Int>
    var expectedSeasons: Set<Int>
    var updated: Date
    var latestCheckedSeason: Int
    var validity: LabStatsValidity? = nil
    var complete: Bool { expectedSeasons.isSubset(of: checkedSeasons) }
    var total: NHLSeasonLine? { complete ? NHLSeasonLine.total(Array(seasons.values)) : nil }
}

actor NHLPlayers {
    static let forLab = NHLPlayers(client: .forNHL)
    let client: BDLClient
    let directory: URL?
    let year: Int
    struct League: Codable, Sendable {
        let players: [NHLPlayer]
        let stats: [Int: NHLSeasonLine]
        let date: Date
        let checkedAt: Date
        var validity: LabStatsValidity? = nil
    }
    private var memory: League?
    private var flight: Task<League, Error>?
    private var partial: League?
    private var observers: [UUID: @Sendable (League) async -> Void] = [:]
    init(client: BDLClient = .shared, directory: URL? = nil, season: Int = BDLNHLParse.season()) {
        self.client = client; self.directory = directory; year = season
    }
    private var file: NBAFileCache { NBAFileCache(name: client.cacheName("nba-nhl-bdl-league-v1-\(year).json"), directory: directory) }
    func cachedLeague(maxAge: TimeInterval = 7 * 86400) async -> League? {
        if let memory, (0..<maxAge).contains(Date().timeIntervalSince(memory.checkedAt)),
           client.sharedCacheNamespace == nil || memory.validity?.isUsable(at: .now) == true { return memory }
        guard let data = await file.read(), let saved = try? JSONDecoder().decode(League.self, from: data),
              (0..<maxAge).contains(Date().timeIntervalSince(saved.checkedAt)),
              client.sharedCacheNamespace == nil || saved.validity?.isUsable(at: .now) == true else { return nil }
        memory = saved; return saved
    }
    func league(force: Bool, progress: (@Sendable (League) async -> Void)? = nil) async throws -> League {
        if HubStatsTransport.currentScreen?["screen"].string.hasPrefix("teams/") == true {
            return try await fetchLeague(force: force, teamOnly: true, localProgress: progress)
        }
        if !force, let saved = await cachedLeague(maxAge: 3600) { return saved }
        let id = UUID()
        observers[id] = progress
        defer { observers[id] = nil }
        if let partial, let progress { await progress(partial) }
        if let flight { return try await flight.value }
        let task = Task { try await self.fetchLeague(force: force) }; flight = task
        do { let result = try await task.value; flight = nil; partial = nil; return result }
        catch { flight = nil; partial = nil; throw error }
    }
    func cancelPending() async { flight?.cancel(); await client.cancelPending(sport: "nhl") }
    private func fetchLeague(force: Bool, teamOnly: Bool = false, localProgress: (@Sendable (League) async -> Void)? = nil) async throws -> League {
        var playerMap: [Int: NHLPlayer] = [:]
        var raw: [Int: [String: Double]] = [:], date = Date.distantFuture
        var validity: LabStatsValidity?
        let shared = client.sharedCacheNamespace != nil
        func mergeRoster(_ roster: (players: [NHLPlayer], date: Date, validity: LabStatsValidity?)) {
            for player in roster.players { playerMap[player.id] = player }
            date = min(date, roster.date)
            if let value = roster.validity { validity = validity.map { $0.intersecting(value) } ?? value }
        }
        // The shared stat feed identifies players by ID. Its separate season roster
        // supplies team membership before the first team-specific rows can appear.
        if shared { mergeRoster(try await leagueRoster(force: force)) }
        // Direct-provider leader rows can include their own seasonal teams. Paint
        // the visible Home columns before the remaining stats and roster pages.
        let first = ["points", "games_played", "goals", "assists", "plus_minus", "shots",
                     "wins", "games_started", "losses", "ot_losses", "save_pct", "goals_against_average"]
        let rest = Set(NHLPlayerStat.allCases.map(\.apiKey)).subtracting(first).sorted()
        for key in first + rest {
            try Task.checkCancellation()
            let result = try await client.pages("/nhl/v1/player_stats/leaders?season=\(year)&type=\(key)&postseason=false", ttl: 3600, force: force)
            if let value = result.validity { validity = validity.map { $0.intersecting(value) } ?? value }
            date = min(date, result.date); var seen = Set<Int>()
            for row in result.rows {
                guard let id = Int(row["player"]["id"].string), seen.insert(id).inserted,
                      Int(row["season"].string) == year, row["postseason"].exists, !row["postseason"].bool,
                      row["name"].string == key else { throw BDLError.invalidResponse }
                if playerMap[id] == nil { playerMap[id] = try NHLPlayer(row["player"], season: year) }
                if let value = row["value"].number, value.isFinite { raw[id, default: [:]][key] = value }
            }
            var update = Self.league(players: playerMap, raw: raw, date: date)
            update.validity = validity
            if teamOnly { await localProgress?(update) }
            else {
                partial = update
                for observer in Array(observers.values) { await observer(update) }
            }
        }
        if !shared { mergeRoster(try await leagueRoster(force: force)) }
        try Task.checkCancellation()
        var result = Self.league(players: playerMap, raw: raw, date: date)
        result.validity = validity
        if !teamOnly { await file.write(try JSONEncoder().encode(result)); memory = result }
        return result
    }
    private func leagueRoster(force: Bool) async throws -> (players: [NHLPlayer], date: Date, validity: LabStatsValidity?) {
        let roster = try await client.pages("/nhl/v1/players?seasons[]=\(year)&per_page=100", ttl: 86400, force: force)
        let players = try roster.rows.map { try NHLPlayer($0, season: year) }
        guard !players.isEmpty, Set(players.map(\.id)).count == players.count,
              players.allSatisfy({ !$0.teamIDs.isEmpty }) else { throw BDLError.invalidResponse }
        return (players, roster.date, roster.validity)
    }
    private static func league(players playerMap: [Int: NHLPlayer], raw: [Int: [String: Double]], date: Date) -> League {
        let players = playerMap.values.sorted { $0.id < $1.id }
        var stats: [Int: NHLSeasonLine] = [:]
        for player in players {
            let values = Dictionary(uniqueKeysWithValues: NHLPlayerGroup.initial(position: player.position).columns.compactMap { stat in
                raw[player.id]?[stat.apiKey].map { (stat.rawValue, $0) }
            })
            if !values.isEmpty { stats[player.id] = NHLSeasonLine(values: values) }
        }
        return League(players: players, stats: stats, date: date, checkedAt: .now)
    }
    func player(_ id: Int, force: Bool = false) async throws -> NHLPlayer {
        guard id > 0 else { throw BDLError.invalidResponse }
        do {
            let response = try await client.pages("/nhl/v1/players?player_ids[]=\(id)&per_page=100", ttl: 86400, force: force, cancelWithCaller: true)
            guard response.rows.count == 1, let row = response.rows.first else { throw BDLError.invalidResponse }
            try Task.checkCancellation()
            let player = try NHLPlayer(row)
            guard player.id == id else { throw BDLError.invalidResponse }
            return player
        } catch APIError.http(status: 503) {
            throw LabStatsError.biographyUnavailable
        }
    }

    private func rosterRoute(_ team: String) throws -> String {
        "/nhl/v1/players?team_ids[]=\(try BDLNHLParse.providerID(team))&seasons[]=\(year)&per_page=100"
    }
    private func parseRoster(_ rows: [NBAJSON], team: String) throws -> [NHLPlayer] {
        let players = try rows.map { try NHLPlayer($0, season: year) }
        guard Set(players.map(\.id)).count == players.count, players.allSatisfy({ $0.teamIDs.contains(team) }) else { throw BDLError.invalidResponse }
        return players.sorted { $0.name < $1.name }
    }
    func cachedRoster(team: String) async throws -> (players: [NHLPlayer], date: Date, validity: LabStatsValidity?)? {
        guard let result = try await client.cachedPages(rosterRoute(team), maxAge: 7 * 86400) else { return nil }
        return (try parseRoster(result.rows, team: team), result.date, result.validity)
    }
    func roster(team: String, force: Bool) async throws -> (players: [NHLPlayer], date: Date, validity: LabStatsValidity?) {
        let result = try await client.pages(rosterRoute(team), ttl: 86400, force: force)
        return (try parseRoster(result.rows, team: team), result.date, result.validity)
    }
    func cachedStats(team: String) async throws -> (stats: [Int: NHLSeasonLine], date: Date, validity: LabStatsValidity?)? {
        guard let result = await cachedLeague() else { return nil }; return (result.stats, result.date, result.validity)
    }
    func stats(team: String, force: Bool) async throws -> (stats: [Int: NHLSeasonLine], date: Date, validity: LabStatsValidity?) {
        let result = try await league(force: force); return (result.stats, result.date, result.validity)
    }
    private func cache(_ id: Int, _ phase: BDLCareerPhase, progress: Bool = false) -> NBAFileCache {
        NBAFileCache(name: client.cacheName("nba-nhl-bdl-career\(progress ? "-progress" : "")-v1-\(id)-\(phase.rawValue).json"), directory: directory)
    }
    func saved(_ id: Int, phase: BDLCareerPhase) async -> NHLCareerSnapshot? {
        guard let data = await cache(id, phase).read(), let saved = try? JSONDecoder().decode(NHLCareerSnapshot.self, from: data), saved.complete,
              client.sharedCacheNamespace == nil || saved.validity?.isUsable(at: .now) == true,
              saved.latestCheckedSeason <= year, (client.sharedCacheNamespace != nil || (0..<(30 * 86400)).contains(Date().timeIntervalSince(saved.updated))) else { return nil }
        return saved
    }
    func career(_ id: Int, phase: BDLCareerPhase, force: Bool, progress: @Sendable (NHLCareerSnapshot) async -> Void) async throws -> NHLCareerSnapshot {
        if client.sharedCacheNamespace != nil {
            let response = try await client.sharedCareer(player: id, sport: .nhl, phase: phase, force: force)
            let raw = try response.json["data"].array[0], years = raw["checkedYears"].array.compactMap { Int($0.string) }
            guard !years.isEmpty, Set(years).count == years.count, years.allSatisfy({ (1900...year).contains($0) }),
                  raw["seasons"].array.count == years.count, raw["latestCheckedSeason"].number == Double(year),
                  let validity = response.validity else { throw LabStatsError.unavailable }
            var result = NHLCareerSnapshot(seasons: [:], checkedSeasons: Set(years), expectedSeasons: Set(years), updated: response.date, latestCheckedSeason: year, validity: validity)
            var seen = Set<Int>()
            for season in raw["seasons"].array {
                guard let y = Int(season["year"].string), Set(years).contains(y), seen.insert(y).inserted else { throw LabStatsError.unavailable }
                let line = try NHLSeasonLine(season["rows"].array, goalie: raw["goalie"].bool)
                if !line.values.isEmpty { result.seasons[y] = line }
            }
            await cache(id, phase).write(try JSONEncoder().encode(result))
            return result
        }
        guard id > 0 else { throw BDLError.invalidResponse }
        let detail = try await client.pages("/nhl/v1/players?player_ids[]=\(id)&per_page=100", ttl: 86400, force: force, cancelWithCaller: true)
        guard detail.rows.count == 1, let row = detail.rows.first, Int(row["id"].string) == id else { throw BDLError.invalidResponse }
        // The unfiltered player lookup supplies recorded career seasons, including
        // historical franchises. Do not assume MLB's coverage boundary or infer debut.
        let years = Set(try row["teams"].array.map { team -> Int in
            guard let y = Int(team["season"].string), (1900...year).contains(y) else { throw BDLError.invalidResponse }; return y
        })
        guard !years.isEmpty else { throw BDLError.invalidResponse }
        let baseline = await saved(id, phase: phase)
        var result = NHLCareerSnapshot(seasons: [:], checkedSeasons: [], expectedSeasons: years, updated: detail.date, latestCheckedSeason: year)
        if !force, let baseline {
            result.seasons = baseline.seasons.filter { years.contains($0.key) && $0.key < baseline.latestCheckedSeason }
            result.checkedSeasons = baseline.checkedSeasons.intersection(years).filter { $0 < baseline.latestCheckedSeason }
        }
        if !force, let data = await cache(id, phase, progress: true).read(), let pending = try? JSONDecoder().decode(NHLCareerSnapshot.self, from: data),
           pending.expectedSeasons == years, pending.latestCheckedSeason == year, pending.updated >= (baseline?.updated ?? .distantPast),
           (0..<(7 * 86400)).contains(Date().timeIntervalSince(pending.updated)) { result = pending }
        await progress(result)
        for season in years.sorted(by: >) where !result.checkedSeasons.contains(season) {
            try Task.checkCancellation()
            let response = try await client.pages("/nhl/v1/players/\(id)/season_stats?season=\(season)&postseason=\(phase == .playoffs ? "true" : "false")", ttl: 86400, force: force, cancelWithCaller: true)
            let line = try NHLSeasonLine(response.rows, goalie: row["position_code"].string == "G")
            try Task.checkCancellation()
            result.seasons[season] = line.values.isEmpty ? nil : line
            result.checkedSeasons.insert(season); result.updated = min(result.updated, response.date)
            await cache(id, phase, progress: true).write(try JSONEncoder().encode(result)); await progress(result)
        }
        try Task.checkCancellation()
        await cache(id, phase).write(try JSONEncoder().encode(result)); await cache(id, phase, progress: true).remove()
        return result
    }
}
