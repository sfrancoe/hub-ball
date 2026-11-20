import Foundation

nonisolated struct BDLPlayer: Codable, Identifiable, Sendable {
    let id: Int
    let name: String
    let position: String
    let draftYear: Int?
    let jersey: String?

    init(_ row: NBAJSON) throws {
        guard let id = Int(row["id"].string), id > 0 else { throw BDLError.invalidResponse }
        let name = [row["first_name"].string, row["last_name"].string]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !name.isEmpty else { throw BDLError.invalidResponse }
        self.id = id
        self.name = name
        position = row["position"].string
        jersey = row["jersey_number"].exists ? row["jersey_number"].string : nil
        draftYear = Int(row["draft_year"].string)
    }
}

nonisolated enum BDLCareerPhase: String, CaseIterable, Identifiable, Sendable {
    case regular, playoffs
    var id: String { rawValue }
    var title: String {
        switch self {
        case .regular: "Regular season"
        case .playoffs: "Playoffs"
        }
    }
}

nonisolated enum BDLCareerStat: String, CaseIterable, Identifiable, Sendable {
    case games, pts, reb, ast, stl, blk, min, fgm, fga, fgPct, fg3m, fg3a, fg3Pct, ftm, fta, ftPct
    case oreb, dreb, turnover, pf, plusMinus
    var id: String { rawValue }
    var label: String {
        switch self {
        case .games: "Games played"
        case .pts: "Points"
        case .reb: "Rebounds"
        case .ast: "Assists"
        case .stl: "Steals"
        case .blk: "Blocks"
        case .min: "Minutes"
        case .fgm: "Field goals made"
        case .fga: "Field goals attempted"
        case .fgPct: "Field goal percentage"
        case .fg3m: "Three-pointers made"
        case .fg3a: "Three-pointers attempted"
        case .fg3Pct: "Three-point percentage"
        case .ftm: "Free throws made"
        case .fta: "Free throws attempted"
        case .ftPct: "Free throw percentage"
        case .oreb: "Offensive rebounds"
        case .dreb: "Defensive rebounds"
        case .turnover: "Turnovers"
        case .pf: "Personal fouls"
        case .plusMinus: "Plus/minus"
        }
    }
    var abbreviation: String {
        switch self {
        case .games: "GP"
        case .fgPct: "FG%"
        case .fg3m: "3PM"
        case .fg3a: "3PA"
        case .fg3Pct: "3P%"
        case .ftPct: "FT%"
        case .turnover: "TOV"
        case .plusMinus: "+/−"
        default: rawValue.uppercased()
        }
    }
    var shootingPair: (BDLCareerStat, BDLCareerStat)? {
        switch self {
        case .fgPct: (.fgm, .fga)
        case .fg3Pct: (.fg3m, .fg3a)
        case .ftPct: (.ftm, .fta)
        default: nil
        }
    }
    var boxKey: String? {
        if self == .games || shootingPair != nil { return nil }
        return self == .plusMinus ? "plus_minus" : rawValue
    }
}

nonisolated struct BDLCareerLine: Codable, Sendable {
    private(set) var games = 0
    private(set) var teams: Set<String> = []
    private var counts: [String: Int] = [:] // Minutes stored as seconds.
    private var missing: Set<String> = []
    private var averages: [String: Double]?
    var isAverageOnly: Bool { averages != nil }

    mutating func add(_ other: Self) {
        games += other.games
        teams.formUnion(other.teams)
        for (key, value) in other.counts { counts[key, default: 0] += value }
        missing.formUnion(other.missing)
    }

    init() {}
    init(box: NBAJSON) {
        let minutes = Self.seconds(box["min"].string)
        for stat in BDLCareerStat.allCases {
            guard let key = stat.boxKey else { continue }
            if let value = stat == .min ? minutes : Int(box[key].string) { counts[key] = value }
            else { missing.insert(key) }
        }
        // BDL includes zero-minute placeholder rows. A nonzero box stat can still
        // establish participation in a game whose minutes were rounded to zero.
        guard counts.values.contains(where: { $0 != 0 }) else { return }
        games = 1
        let team = box["team"]["abbreviation"].string
        if !team.isEmpty { teams.insert(team) }
    }

    init(seasonAverages stats: NBAJSON) throws {
        guard let games = Int(stats["gp"].string), games > 0 else { throw BDLError.invalidResponse }
        self.games = games
        var values: [String: Double] = [:]
        for stat in BDLCareerStat.allCases {
            let key: String
            switch stat {
            case .fgPct: key = "fg_pct"
            case .fg3Pct: key = "fg3_pct"
            case .ftPct: key = "ft_pct"
            case .turnover: key = "tov"
            default: key = stat.boxKey ?? stat.rawValue
            }
            if let value = stats[key].number {
                values[stat.rawValue] = value * (stat.shootingPair == nil ? 1 : 100)
            }
        }
        averages = values
    }

    private static func seconds(_ minutes: String) -> Int? {
        let parts = minutes.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard let first = parts.first, let whole = Int(first), (0...100).contains(whole) else { return nil }
        if parts.count == 1 { return whole * 60 }
        guard parts.count == 2, let second = Int(parts[1]), (0..<60).contains(second) else { return nil }
        return whole * 60 + second
    }

    func value(_ stat: BDLCareerStat, perGame: Bool) -> Double? {
        guard games > 0 else { return nil }
        if stat == .games { return Double(games) }
        if let averages {
            // Rounded source averages cannot recover exact season totals.
            return perGame || stat.shootingPair != nil ? averages[stat.rawValue] : nil
        }
        if let (made, attempts) = stat.shootingPair {
            guard let m = value(made, perGame: false), let a = value(attempts, perGame: false), a > 0 else { return nil }
            return m / a * 100
        }
        guard let key = stat.boxKey, !missing.contains(key), let count = counts[key] else { return nil }
        return Double(count) / (stat == .min ? 60 : 1) / (perGame ? Double(games) : 1)
    }
}

nonisolated struct BDLCareerSnapshot: Codable, Sendable {
    let seasons: [Int: BDLCareerLine]
    let updated: Date
    let latestCheckedSeason: Int
    var validity: LabStatsValidity? = nil
    var total: BDLCareerLine {
        seasons.values.reduce(into: BDLCareerLine()) { $0.add($1) }
    }
}

nonisolated struct BDLCareerAccumulator: Codable, Sendable {
    private(set) var seasons: [Int: BDLCareerLine] = [:]
    private var games: Set<Int> = []
    var gameCount: Int { seasons.values.reduce(0) { $0 + $1.games } }
    mutating func ingest(_ rows: [NBAJSON], playerID: Int) throws {
        for row in rows {
            let game = row["game"]
            guard Int(row["player"]["id"].string) == playerID,
                  let gameID = Int(game["id"].string),
                  let season = Int(game["season"].string) else { throw BDLError.invalidResponse }
            guard !game["postponed"].bool,
                  game["status_state"].string == "final" ||
                    (game["status_state"].string.isEmpty && game["status"].string == "Final") else { continue }
            let line = BDLCareerLine(box: row)
            guard line.games > 0, games.insert(gameID).inserted else { continue }
            seasons[season, default: BDLCareerLine()].add(line)
        }
    }
}

nonisolated struct BDLCareerProgress: Sendable {
    let gamesLoaded: Int
    let recentSeasons: BDLCareerSnapshot?
}

private nonisolated struct BDLCareerCheckpoint: Codable, Sendable {
    let route: String
    var cursor: String?
    var accumulator: BDLCareerAccumulator
    var recentSeasons: [Int: BDLCareerLine]
    var seenCursors: Set<String>
    var observed: Date
    var recentObserved: Date
    var updated: Date
}

/// NBA career data shares the Lab's credential, cache budget and request gate.
nonisolated struct BDLPlayers: Sendable {
    var client: BDLClient = .shared
    var directory: URL? = nil
    var sharedStats: LabStatsTransport? = nil

    static var forLab: Self {
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["NBA_UI_PLAYERS_FIXTURE"] != nil {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [BDLPlayersUIFixture.self]
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let client = BDLClient(api: APIClient(session: URLSession(configuration: configuration)),
                                   spacing: 0, directory: directory, credential: { "fixture" })
            return Self(client: client, directory: directory)
        }
        #endif
        return Self()
    }

    func player(_ id: Int, force: Bool = false) async throws -> BDLPlayer {
        guard id > 0 else { throw BDLError.invalidResponse }
        let response = try await client.request("/nba/v1/players/\(id)", ttl: 86400, force: force, cancelWithCaller: true)
        let row = try response.json["data"]
        try Task.checkCancellation()
        let player = try BDLPlayer(row)
        guard player.id == id else { throw BDLError.invalidResponse }
        return player
    }

    static func rosterRoute(teamID: String) throws -> String {
        guard let providerID = BDLParse.teamIDs.first(where: { $0.value == teamID })?.key else {
            throw BDLError.invalidResponse
        }
        return "/nba/v1/players/active?team_ids[]=\(providerID)&per_page=100"
    }

    private static func rosterPlayers(_ rows: [NBAJSON], teamID: String, league: Bool) throws -> [BDLPlayer] {
        var players: [Int: BDLPlayer] = [:]
        for row in rows {
            let belongs = try BDLParse.teamID(row["team"]) == teamID
            guard belongs else {
                if league { continue }
                throw BDLError.invalidResponse
            }
            let player = try BDLPlayer(row)
            players[player.id] = player
        }
        return players.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func cachedRoster(teamID: String, maxAge: TimeInterval = 7 * 86400) async throws -> (players: [BDLPlayer], date: Date, validity: LabStatsValidity?)? {
        let route = try Self.rosterRoute(teamID: teamID)
        let team = try await client.cachedPages(route, maxAge: maxAge)
        let league = try await client.cachedPages("/nba/v1/players/active?per_page=100", maxAge: maxAge)
        if let team, team.date >= (league?.date ?? .distantPast) {
            return (try Self.rosterPlayers(team.rows, teamID: teamID, league: false), team.date, team.validity)
        }
        if let league {
            return (try Self.rosterPlayers(league.rows, teamID: teamID, league: true), league.date, league.validity)
        }
        return nil
    }

    func roster(teamID: String, force: Bool) async throws -> (players: [BDLPlayer], date: Date, validity: LabStatsValidity?) {
        if !force, let saved = try await cachedRoster(teamID: teamID, maxAge: 86400) { return saved }
        let response = try await client.pages(Self.rosterRoute(teamID: teamID), ttl: 86400,
                                              force: force, cancelWithCaller: true)
        return (try Self.rosterPlayers(response.rows, teamID: teamID, league: false), response.date, response.validity)
    }

    static func seasonStatsRoute() -> String {
        "/nba/v1/season_averages/general?season=\(BDLParse.season())&season_type=regular&type=base&per_page=100"
    }

    private static func seasonStats(_ rows: [NBAJSON]) throws -> [Int: BDLCareerLine] {
        var result: [Int: BDLCareerLine] = [:]
        for row in rows {
            guard let id = Int(row["player"]["id"].string) else { throw BDLError.invalidResponse }
            guard (row["stats"]["gp"].number ?? 0) > 0 else { continue }
            result[id] = try BDLCareerLine(seasonAverages: row["stats"])
        }
        return result
    }

    func cachedSeasonStats() async throws -> (stats: [Int: BDLCareerLine], date: Date, validity: LabStatsValidity?)? {
        guard let response = try await client.cachedPages(Self.seasonStatsRoute(), maxAge: 7 * 86400) else { return nil }
        return (try Self.seasonStats(response.rows), response.date, response.validity)
    }

    func seasonStats(force: Bool) async throws -> (stats: [Int: BDLCareerLine], date: Date, validity: LabStatsValidity?) {
        let response = try await client.pages(Self.seasonStatsRoute(), ttl: 3600, force: force, cancelWithCaller: true)
        return (try Self.seasonStats(response.rows), response.date, response.validity)
    }

    private func cache(_ id: Int, _ phase: BDLCareerPhase) -> NBAFileCache {
        NBAFileCache(name: client.cacheName("nba-bdl-career-v1-\(id)-\(phase.rawValue).json"), directory: directory)
    }

    func saved(_ id: Int, phase: BDLCareerPhase) async -> BDLCareerSnapshot? {
        if sharedStats != nil || LabStatsConfiguration.enabled { return nil }
        guard let data = await cache(id, phase).read(),
              let saved = try? JSONDecoder().decode(BDLCareerSnapshot.self, from: data),
              client.sharedCacheNamespace == nil || saved.validity?.isUsable(at: .now) == true,
              (client.sharedCacheNamespace != nil || (0..<(30 * 86400)).contains(Date().timeIntervalSince(saved.updated))) else { return nil }
        return saved
    }

    func career(_ id: Int, phase: BDLCareerPhase, saved: BDLCareerSnapshot?, force: Bool,
                progress: @Sendable (BDLCareerProgress) async -> Void) async throws -> BDLCareerSnapshot {
        if let transport = sharedStats ?? (LabStatsConfiguration.enabled ? .shared : nil) {
            return try await transport.career(id, phase: phase, force: force)
        }
        if client.sharedCacheNamespace != nil {
            let response = try await client.sharedCareer(player: id, sport: .nba, phase: phase, force: force)
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .custom { decoder in
                let raw = try decoder.singleValueContainer().decode(String.self)
                guard let date = ISO8601DateFormatter.labStats.date(from: raw) else { throw LabStatsError.unavailable }; return date
            }
            var result = try decoder.decode(BDLCareerSnapshot.self, from: JSONEncoder().encode(response.json["data"].array[0]))
            guard result.latestCheckedSeason == BDLParse.season(), let validity = response.validity else { throw LabStatsError.unavailable }
            result.validity = validity
            return result
        }
        let year = BDLParse.season()
        var route = "/nba/v1/stats?player_ids[]=\(id)&season_type=\(phase.rawValue)&per_page=100"
        // Completed history survives refreshes. Only seasons since the last check
        // need to be fetched again, including across a season rollover.
        let baseline = saved.flatMap { $0.latestCheckedSeason <= year ? $0 : nil }
        if let baseline {
            for season in baseline.latestCheckedSeason...year { route += "&seasons[]=\(season)" }
        }
        let checkpointFile = NBAFileCache(name: client.cacheName("nba-bdl-career-progress-v1-\(id)-\(phase.rawValue).json"), directory: directory)
        var checkpoint = BDLCareerCheckpoint(route: route, cursor: nil, accumulator: .init(), recentSeasons: [:], seenCursors: [],
                                            observed: .distantFuture, recentObserved: .distantFuture, updated: .now)
        if !force, let data = await checkpointFile.read(),
           let savedProgress = try? JSONDecoder().decode(BDLCareerCheckpoint.self, from: data),
           savedProgress.route == route,
           (0..<(7 * 86400)).contains(Date().timeIntervalSince(savedProgress.updated)) {
            checkpoint = savedProgress
        }
        func report(_ checkpoint: BDLCareerCheckpoint) async {
            let recent = checkpoint.recentSeasons.isEmpty ? nil : BDLCareerSnapshot(
                seasons: checkpoint.recentSeasons, updated: checkpoint.recentObserved, latestCheckedSeason: year)
            await progress(BDLCareerProgress(gamesLoaded: checkpoint.accumulator.gameCount, recentSeasons: recent))
        }
        if baseline == nil, checkpoint.recentSeasons[year] == nil, phase == .regular,
           let current = try? await client.cachedPages(
            "/nba/v1/season_averages/general?season=\(year)&season_type=regular&type=base&per_page=100", maxAge: 7 * 86400),
           let row = current.rows.first(where: { Int($0["player"]["id"].string) == id }),
           let average = try? BDLCareerLine(seasonAverages: row["stats"]) {
            checkpoint.recentSeasons[year] = average
            checkpoint.recentObserved = current.date
        }
        await report(checkpoint)

        // A recent season fits in one page in most cases. Publish each completed
        // season immediately instead of making the screen wait for an entire career.
        if baseline == nil {
            for season in stride(from: year, through: year - 1, by: -1) where checkpoint.recentSeasons[season]?.isAverageOnly != false {
                let recentRoute = "/nba/v1/stats?player_ids[]=\(id)&season_type=\(phase.rawValue)&per_page=100&seasons[]=\(season)"
                let response = try await client.pages(recentRoute, ttl: 86400, force: force, cancelWithCaller: true)
                try Task.checkCancellation()
                var recent = BDLCareerAccumulator()
                try recent.ingest(response.rows, playerID: id)
                // Retain empty seasons too, so revisits don't repeat empty requests.
                checkpoint.recentSeasons[season] = recent.seasons[season] ?? BDLCareerLine()
                checkpoint.recentObserved = min(checkpoint.recentObserved, response.date)
                checkpoint.updated = .now
                await checkpointFile.write(try JSONEncoder().encode(checkpoint))
                await report(checkpoint)
            }
        }

        repeat {
            try Task.checkCancellation()
            let pageRoute = route + (checkpoint.cursor.map { "&cursor=\($0)" } ?? "")
            let page = try await client.request(pageRoute, ttl: 86400, force: force, cancelWithCaller: true)
            try Task.checkCancellation()
            let json = try page.json
            guard case .array(let rows) = json["data"], case .object = json["meta"] else { throw BDLError.invalidResponse }
            try checkpoint.accumulator.ingest(rows, playerID: id)
            checkpoint.observed = min(checkpoint.observed, page.date)
            let next = json["meta"]["next_cursor"]
            let cursor = next.exists ? next.string : nil
            if let cursor {
                guard let number = Int(cursor), number > 0, cursor != checkpoint.cursor,
                      checkpoint.seenCursors.insert(cursor).inserted,
                      checkpoint.seenCursors.count < 100 else { throw BDLError.invalidResponse }
            }
            checkpoint.cursor = cursor
            checkpoint.updated = .now
            if cursor != nil { await checkpointFile.write(try JSONEncoder().encode(checkpoint)) }
            await report(checkpoint)
        } while checkpoint.cursor != nil
        var seasons = baseline.map { saved in saved.seasons.filter { $0.key < saved.latestCheckedSeason } } ?? [:]
        seasons.merge(checkpoint.accumulator.seasons) { _, newer in newer }
        let snapshot = BDLCareerSnapshot(seasons: seasons, updated: checkpoint.observed, latestCheckedSeason: year)
        try Task.checkCancellation()
        await cache(id, phase).write(try JSONEncoder().encode(snapshot))
        await checkpointFile.remove()
        return snapshot
    }

}

#if HUB_NBA_PROTOTYPE && DEBUG
/// Offline UI tests inject route bodies; all parsing, pagination and rendering stay real.
private nonisolated final class BDLPlayersUIFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let route = url.path + (url.query(percentEncoded: false).map { "?" + $0 } ?? "")
        let json = ProcessInfo.processInfo.environment["NBA_UI_PLAYERS_FIXTURE"] ?? ""
        let fixtures = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))
        let body = fixtures?[route]
        let response = HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let body { client?.urlProtocol(self, didLoad: Data(body.utf8)) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif
