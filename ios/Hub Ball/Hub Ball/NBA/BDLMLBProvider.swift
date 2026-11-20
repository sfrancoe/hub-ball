import Foundation

actor BDLMLBProvider: NBADataProvider {
    static let shared = BDLMLBProvider(client: .forMLB)
    let client: BDLClient
    nonisolated var snapshotCacheNamespace: String? { client.sharedCacheNamespace.map { $0 + "mlb-" } }
    private var validities: [String: LabStatsValidity] = [:]
    func validityAt(_ resource: String) -> LabStatsValidity? { validities[resource] }
    private let year: Int
    private let calendar: Calendar
    private let directory: URL?
    private var observations: [String: Date] = [:]
    private var seasonFeed: (value: NBALeaders, date: Date, checkedAt: Date)?
    private var leagueFlight: Task<NBALeaders, Error>?
    private struct SavedLeaders: Codable { let value: NBALeaders; let date: Date; let checkedAt: Date }
    init(client: BDLClient = .shared, season: Int = BDLMLBParse.season(), directory: URL? = nil, calendar: Calendar = .current) {
        self.client = client; year = season; self.directory = directory; self.calendar = calendar
    }
    func observedAt(_ key: String) -> Date? { observations[key] }
    func cancelPending() async {
        leagueFlight?.cancel()
        await client.cancelPending(sport: "mlb")
    }
    private func scheduleRoute(_ team: String) throws -> String {
        "/mlb/v1/games?team_ids[]=\(try BDLMLBParse.providerID(team))&seasons[]=\(year)&per_page=100"
    }
    private func schedule(_ rows: [NBAJSON], team: String) throws -> NBASchedule {
        guard rows.allSatisfy({ Int($0["season"].string) == year && ["regular", "postseason", "spring_training"].contains($0["season_type"].string) }) else { throw BDLError.invalidResponse }
        let games = try rows.filter { $0["season_type"].string != "spring_training" }.map(BDLMLBParse.game).sorted { $0.date < $1.date }
        guard games.allSatisfy({ $0.home.teamID == team || $0.away.teamID == team }), Set(games.map(\.id)).count == games.count else { throw BDLError.invalidResponse }
        return NBASchedule(season: String(year), games: games)
    }
    func cachedSchedule(team: String) async throws -> (value: NBASchedule, date: Date)? {
        guard let saved = try await client.cachedPages(scheduleRoute(team), maxAge: 7 * 86400) else { return nil }
        return (try schedule(saved.rows, team: team), saved.date)
    }
    func schedule(team: String, force: Bool) async throws -> NBASchedule {
        let response = try await client.pages(scheduleRoute(team), ttl: 20, force: force)
        validities["schedule-" + team] = response.validity
        let result = try schedule(response.rows, team: team)
        observations["schedule-" + team] = response.date
        return result
    }
    func scoreboard(force: Bool) async throws -> [NBAGame] { try await scoreboard(on: .now, force: force) }
    func scoreboard(on date: Date, force: Bool) async throws -> [NBAGame] {
        let start = calendar.startOfDay(for: date), end = calendar.date(byAdding: .day, value: 1, to: start)!
        let days = Set([BDLMLBParse.day(start), BDLMLBParse.day(end.addingTimeInterval(-1))]).sorted()
        var games: [NBAGame] = [], observed = Date.distantFuture
        var validity: LabStatsValidity?
        for day in days {
            let response = try await client.pages("/mlb/v1/games?dates[]=\(day)&per_page=100", ttl: 20, force: force)
            if let value = response.validity { validity = validity.map { $0.intersecting(value) } ?? value }
            games += try response.rows.filter { $0["season_type"].string != "spring_training" }.map(BDLMLBParse.game); observed = min(observed, response.date)
        }
        observations["games-" + String(Int(start.timeIntervalSince1970))] = observed
        validities["games-" + String(Int(start.timeIntervalSince1970))] = validity
        return Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new }).values
            .filter { $0.date >= start && $0.date < end }.sorted { $0.date < $1.date }
    }
    /// Disk/memory only: publish saved league standings before request pacing.
    func cachedStandings() async throws -> (value: [NBAStanding], date: Date)? {
        guard let saved = try await client.cachedPages("/mlb/v1/standings?season=\(year)", maxAge: 7 * 86400) else { return nil }
        return (try BDLMLBParse.standings(saved.rows, season: year), saved.date)
    }
    func standings(force: Bool) async throws -> [NBAStanding] {
        let response = try await client.pages("/mlb/v1/standings?season=\(year)", ttl: 300, force: force)
        validities["standings"] = response.validity
        let result = try BDLMLBParse.standings(response.rows, season: year)
        observations["standings"] = response.date
        return result
    }
    func stats(team: String, force: Bool) async throws -> [NBAStat] {
        let response = try await client.pages("/mlb/v1/teams/season_stats?season=\(year)&team_id=\(try BDLMLBParse.providerID(team))&season_type=regular", ttl: 3600, force: force)
        validities["stats-" + team] = response.validity
        guard let row = response.rows.first, response.rows.count == 1, Int(row["season"].string) == year else { throw BDLError.invalidResponse }
        observations["stats-" + team] = response.date
        return [MLBPlayerStat.homeRuns, .average, .era, .whip].map { stat in
            NBAStat(id: stat.rawValue, label: stat.label, display: stat.display(row[stat.rawValue].number), value: row[stat.rawValue].number)
        }
    }
    private func leaderFile(_ team: String) -> NBAFileCache { NBAFileCache(name: client.cacheName("nba-mlb-bdl-leaders-v1-\(year)-\(team).json"), directory: directory) }
    func cachedLeaders(team: String, maxAge: TimeInterval = 7 * 86400) async -> (value: NBALeaders, date: Date)? {
        if client.sharedCacheNamespace != nil { return nil }
        let data = await leaderFile(team).read()
        guard let data, let saved = try? JSONDecoder().decode(SavedLeaders.self, from: data),
              (0..<maxAge).contains(Date().timeIntervalSince(saved.checkedAt)) else { return nil }
        return (saved.value, saved.date)
    }
    func leaders(team: String?, force: Bool) async throws -> NBALeaders {
        if let team, HubStatsTransport.currentScreen?["screen"].string.hasPrefix("teams/") == true {
            let id = try BDLMLBParse.providerID(team)
            let response = try await client.pages("/mlb/v1/season_stats?season=\(year)&season_type=regular&team_id=\(id)&per_page=100", ttl: 3600, force: force)
            guard try response.rows.allSatisfy({ try BDLMLBParse.seasonTeam($0).id == team }) else { throw BDLError.invalidResponse }
            validities["leaders-" + team] = response.validity
            observations["leaders-" + team] = response.date
            return try BDLMLBParse.leaders(response.rows, teamID: team, season: year)
        }
        if let team, LabSport.mlb.team(team) == nil { throw BDLError.invalidResponse }
        if !force, let team, let saved = await cachedLeaders(team: team, maxAge: 3600) {
            observations["leaders-" + team] = saved.date
            return saved.value
        }
        let feed: NBALeaders
        if !force, let saved = seasonFeed, Date().timeIntervalSince(saved.checkedAt) < 3600 {
            feed = saved.value
        } else if let task = leagueFlight { feed = try await task.value }
        else {
            let task = Task { try await self.fetchLeague(force: force) }
            leagueFlight = task
            do { feed = try await task.value; leagueFlight = nil }
            catch { leagueFlight = nil; throw error }
        }
        guard let team else { return feed }
        observations["leaders-" + team] = observations["leaders"]
        return NBALeaders(season: feed.season, categories: feed.categories.map {
            NBALeaderCategory(id: $0.id, label: $0.label, abbreviation: $0.abbreviation, leaders: $0.leaders.filter { $0.teamID == team })
        })
    }
    private func fetchLeague(force: Bool) async throws -> NBALeaders {
        if !force {
            var saved: [NBALeaders] = [], date = Date.distantFuture
            for team in LabSport.mlb.teams {
                guard let entry = await cachedLeaders(team: team.id, maxAge: 3600) else { break }
                saved.append(entry.value); date = min(date, entry.date)
            }
            if saved.count == 30 {
                let result = Self.combine(saved, season: year)
                seasonFeed = (result, date, .now); observations["leaders"] = date
                return result
            }
        }
        // The upstream team_id filter can disagree with its season row's team.
        // Fully paginate the league once, attribute by season team, then derive all
        // scopes from that same complete observation. Never use biography teams.
        let response = try await client.pages("/mlb/v1/season_stats?season=\(year)&season_type=regular&per_page=100", ttl: 3600, force: force)
        var rows: [String: [NBAJSON]] = [:], ids = Set<Int>()
        for row in response.rows {
            let team = try BDLMLBParse.seasonTeam(row)
            let player = try MLBPlayer(row["player"])
            guard ids.insert(player.id).inserted else { throw BDLError.invalidResponse }
            rows[team.id, default: []].append(row)
        }
        // Validate the entire response before replacing any derived snapshot.
        let feeds = try LabSport.mlb.teams.map { team in
            try BDLMLBParse.leaders(rows[team.id] ?? [], teamID: team.id, season: year)
        }
        try Task.checkCancellation()
        for (team, feed) in zip(LabSport.mlb.teams, feeds) {
            await leaderFile(team.id).write(try JSONEncoder().encode(SavedLeaders(value: feed, date: response.date, checkedAt: .now)))
            observations["leaders-" + team.id] = response.date
            validities["leaders-" + team.id] = response.validity
        }
        let result = Self.combine(feeds, season: year)
        seasonFeed = (result, response.date, .now); observations["leaders"] = response.date
        validities["leaders"] = response.validity
        return result
    }
    nonisolated static func combine(_ feeds: [NBALeaders], season: Int) -> NBALeaders {
        NBALeaders(season: String(season), categories: LabSport.mlb.allLeaderCategories.map { key, short, label in
            var players: [NBALeader] = []
            for feed in feeds {
                if let category = feed.categories.first(where: { $0.id == key }) { players += category.leaders }
            }
            players.sort { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }
            return NBALeaderCategory(id: key, label: label, abbreviation: short, leaders: players)
        })
    }
    func seasonThreePointers(team: String, force: Bool) async throws -> NBALeaders { try await leaders(team: team, force: force) }
    func news(team: String, force: Bool) async throws -> [NBANewsItem] {
        try await MLBNewsProvider().news(team: team, force: force)
    }
    func box(game: String, force: Bool) async throws -> NBABoxScore {
        guard game.hasPrefix("bdl-mlb-"), let id = Int(game.dropFirst(8)) else { throw BDLError.invalidResponse }
        if client.sharedCacheNamespace != nil {
            let response = try await client.sharedBox(game: id, sport: .mlb, force: force)
            let value = try response.json["data"].array[0]
            let parsed = try BDLMLBParse.game(value["game"])
            let box = try BDLMLBParse.box(parsed, rows: value["rows"].array, detail: value["game"])
            guard box.game.id == game else { throw LabStatsError.unavailable }
            observations["box-" + game] = response.date; validities["box-" + game] = response.validity
            return box
        }
        let response = try await client.request("/mlb/v1/games/\(id)", ttl: 20, force: force)
        let parsed = try BDLMLBParse.game(response.json["data"])
        guard parsed.id == game else { throw BDLError.invalidResponse }
        let stats = try await client.pages("/mlb/v1/stats?game_ids[]=\(id)&per_page=100", ttl: parsed.isFinal ? 3600 : 20, force: force)
        let box = try BDLMLBParse.box(parsed, rows: stats.rows, detail: response.json["data"])
        observations["box-" + game] = min(response.date, stats.date)
        return box
    }
}

extension BDLClient {
    static var forMLB: BDLClient {
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["MLB_UI_FIXTURE"] != nil {
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [BDLMLBUIFixture.self]
            return BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0,
                             directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), credential: { "fixture" })
        }
        #endif
        return .shared
    }
}

#if HUB_NBA_PROTOTYPE && DEBUG
private nonisolated final class BDLMLBUIFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "api.balldontlie.io", url.path.hasPrefix("/mlb/v1/"),
              let source = ProcessInfo.processInfo.environment["MLB_UI_FIXTURE"], let data = source.data(using: .utf8),
              let routes = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = routes[url.path + (url.query.map { "?" + ($0.removingPercentEncoding ?? $0) } ?? "")] ?? routes[url.path],
              let response = try? JSONSerialization.data(withJSONObject: payload) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)); return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif
