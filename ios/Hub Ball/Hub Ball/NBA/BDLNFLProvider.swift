import Foundation

actor BDLNFLProvider: NBADataProvider {
    static let shared = BDLNFLProvider(client: .forNFL)
    let client: BDLClient
    nonisolated var snapshotCacheNamespace: String? { client.sharedCacheNamespace.map { $0 + "nfl-" } }
    private var validities: [String: LabStatsValidity] = [:]
    func validityAt(_ resource: String) -> LabStatsValidity? { validities[resource] }
    private let year: Int
    private let calendar: Calendar
    private let directory: URL?
    private var observations: [String: Date] = [:]
    private var leadersInFlight: [String: Task<(NBALeaders, Date), Error>] = [:]
    private var leagueFlight: Task<NBALeaders, Error>?
    private struct SavedLeaders: Codable { let value: NBALeaders; let date: Date; let checkedAt: Date }
    init(client: BDLClient = .shared, season: Int = BDLNFLParse.season(), directory: URL? = nil, calendar: Calendar = .current) {
        self.client = client; year = season; self.directory = directory; self.calendar = calendar
    }
    func observedAt(_ key: String) -> Date? { observations[key] }
    func cancelPending() async {
        leagueFlight?.cancel()
        for task in leadersInFlight.values { task.cancel() }
        await client.cancelPending(sport: "nfl")
    }
    private func scheduleRoute(_ team: String) throws -> String {
        "/nfl/v1/games?team_ids[]=\(try BDLNFLParse.providerID(team))&seasons[]=\(year)&season_types[]=2&season_types[]=3&per_page=100"
    }
    private func schedule(_ rows: [NBAJSON], team: String) throws -> NBASchedule {
        let games = try rows.map(BDLNFLParse.game).sorted { $0.date < $1.date }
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
        let days = Set([BDLNFLParse.day(start), BDLNFLParse.day(end.addingTimeInterval(-1))]).sorted()
        var games: [NBAGame] = [], observed = Date.distantFuture
        var validity: LabStatsValidity?
        for day in days {
            let response = try await client.pages("/nfl/v1/games?dates[]=\(day)&per_page=100", ttl: 20, force: force)
            if let value = response.validity { validity = validity.map { $0.intersecting(value) } ?? value }
            games += try response.rows.map(BDLNFLParse.game); observed = min(observed, response.date)
        }
        observations["games-" + String(Int(start.timeIntervalSince1970))] = observed
        validities["games-" + String(Int(start.timeIntervalSince1970))] = validity
        return Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new }).values
            .filter { $0.date >= start && $0.date < end }.sorted { $0.date < $1.date }
    }
    func leagueWeek(on date: Date, force: Bool) async throws -> [NBAGame] {
        let response = try await client.pages("/nfl/v1/games?seasons[]=\(year)&season_types[]=2&season_types[]=3&per_page=100", ttl: 20, force: force)
        let key = "week-" + String(Int(calendar.startOfDay(for: date).timeIntervalSince1970))
        let games = try response.rows.map(BDLNFLParse.game)
        observations[key] = response.date
        validities[key] = response.validity
        return NFLLeagueCalendar.games(on: date, from: games)
    }

    /// Disk/memory only: publish saved league standings before request pacing.
    func cachedStandings() async throws -> (value: [NBAStanding], date: Date)? {
        guard let saved = try await client.cachedPages("/nfl/v1/standings?season=\(year)", maxAge: 7 * 86400) else { return nil }
        return (try BDLNFLParse.standings(saved.rows, season: year), saved.date)
    }
    func standings(force: Bool) async throws -> [NBAStanding] {
        let response = try await client.pages("/nfl/v1/standings?season=\(year)", ttl: 300, force: force)
        validities["standings"] = response.validity
        let result = try BDLNFLParse.standings(response.rows, season: year)
        observations["standings"] = response.date
        return result
    }
    func stats(team: String, force: Bool) async throws -> [NBAStat] {
        let response = try await client.pages("/nfl/v1/team_season_stats?team_ids[]=\(try BDLNFLParse.providerID(team))&season=\(year)&season_types[]=2&per_page=100", ttl: 3600, force: force)
        validities["stats-" + team] = response.validity
        guard let row = response.rows.first, response.rows.count == 1, try BDLNFLParse.team(row["team"]).id == team,
              Int(row["season"].string) == year else { throw BDLError.invalidResponse }
        observations["stats-" + team] = response.date
        return [("total_points_per_game", "Points per game"), ("net_total_offensive_yards_per_game", "Net yards per game"),
                ("passing_yards_per_game", "Passing yards per game"), ("rushing_yards_per_game", "Rushing yards per game")].map { key, label in
            NBAStat(id: key, label: label, display: row[key].number.map(BDLNFLParse.display) ?? "—", value: row[key].number)
        }
    }
    private func leaderFile(_ team: String) -> NBAFileCache { NBAFileCache(name: client.cacheName("nba-nfl-bdl-leaders-v3-\(year)-\(team).json"), directory: directory) }
    func cachedLeaders(team: String, maxAge: TimeInterval = 7 * 86400, allowLegacy: Bool = true) async -> (value: NBALeaders, date: Date)? {
        if client.sharedCacheNamespace != nil { return nil }
        var data = await leaderFile(team).read()
        if data == nil, allowLegacy {
            data = await NBAFileCache(name: client.cacheName("nba-nfl-bdl-leaders-v2-\(year)-\(team).json"), directory: directory).read()
        }
        guard let data, let saved = try? JSONDecoder().decode(SavedLeaders.self, from: data),
              (0..<maxAge).contains(Date().timeIntervalSince(saved.checkedAt)) else { return nil }
        return (saved.value, saved.date)
    }
    func leaders(team: String?, force: Bool) async throws -> NBALeaders {
        if let team {
            let value: NBALeaders, date: Date
            if let task = leadersInFlight[team] { (value, date) = try await task.value }
            else if !force, let saved = await cachedLeaders(team: team, maxAge: 3600, allowLegacy: false) { (value, date) = saved }
            else {
                let task = Task { try await self.fetchLeaders(team, force: force) }
                leadersInFlight[team] = task
                do { (value, date) = try await task.value; leadersInFlight[team] = nil }
                catch { leadersInFlight[team] = nil; throw error }
                await leaderFile(team).write(try JSONEncoder().encode(SavedLeaders(value: value, date: date, checkedAt: .now)))
            }
            observations["leaders-" + team] = date
            return value
        }
        if let task = leagueFlight { return try await task.value }
        let task = Task {
            try await withThrowingTaskGroup(of: NBALeaders.self) { group in
                for team in LabSport.nfl.teams { group.addTask { try await self.leaders(team: team.id, force: force) } }
                var feeds: [NBALeaders] = []
                for try await feed in group { feeds.append(feed) }
                return Self.combine(feeds, season: self.year)
            }
        }
        leagueFlight = task
        do {
            let result = try await task.value; leagueFlight = nil
            observations["leaders"] = LabSport.nfl.teams.compactMap { observations["leaders-" + $0.id] }.min()
            if client.sharedCacheNamespace != nil {
                let values = LabSport.nfl.teams.compactMap { validities["leaders-" + $0.id] }
                validities["leaders"] = values.count == LabSport.nfl.teams.count ? values.dropFirst().reduce(values[0]) { $0.intersecting($1) } : nil
            }
            return result
        } catch { leagueFlight = nil; throw error }
    }
    nonisolated static func combine(_ feeds: [NBALeaders], season: Int) -> NBALeaders {
        NBALeaders(season: String(season), categories: LabSport.nfl.allLeaderCategories.compactMap { key, short, label in
            // A ranking needs coverage from every team for this statistic.
            guard feeds.allSatisfy({ feed in feed.categories.contains { $0.id == key } }) else { return nil }
            var players: [NBALeader] = []
            for feed in feeds {
                if let category = feed.categories.first(where: { $0.id == key }) { players += category.leaders }
            }
            players.sort { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }
            return NBALeaderCategory(id: key, label: label, abbreviation: short, leaders: players)
        })
    }
    private func fetchLeaders(_ team: String, force: Bool) async throws -> (NBALeaders, Date) {
        let response = try await client.pages("/nfl/v1/season_stats?season=\(year)&team_id=\(try BDLNFLParse.providerID(team))&season_types[]=2&per_page=100", ttl: 3600, force: force)
        let ids = response.rows.map { $0["player"]["id"].string }.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
        guard ids.allSatisfy({ Int($0).map { $0 > 0 } == true }), Set(ids).count == ids.count else { throw BDLError.invalidResponse }
        if ids.isEmpty { validities["leaders-" + team] = response.validity; return (try BDLNFLParse.leaders([], teamID: team, season: year, passesDefended: [:]), response.date) }
        // Season rows use the provider's current team assignment. Fetch each
        // player's full regular season so a traded player's PD matches that scope.
        let route = "/nfl/v1/stats?seasons[]=\(year)&season_types[]=2&" + ids.map { "player_ids[]=\($0)" }.joined(separator: "&") + "&per_page=100"
        let games: (rows: [NBAJSON], date: Date, validity: LabStatsValidity?)
        let totals: [String: Double]
        if client.sharedCacheNamespace != nil {
            do {
                games = try await client.sharedTeamDefense(team: BDLNFLParse.providerID(team), season: year, force: force)
                totals = try BDLNFLParse.passesDefended(games.rows, playerIDs: Set(ids), season: year)
            } catch {
                if APIError.isCancellation(error) { throw error }
                try Task.checkCancellation()
                let seasonLeaders = try BDLNFLParse.leaders(response.rows, teamID: team, season: year, passesDefended: [:])
                let leaders = NBALeaders(season: seasonLeaders.season, categories: seasonLeaders.categories.filter { $0.id != "passesDefended" })
                validities["leaders-" + team] = response.validity
                return (leaders, response.date)
            }
        } else {
            games = try await client.pages(route, ttl: 3600, force: force)
            totals = try BDLNFLParse.passesDefended(games.rows, playerIDs: Set(ids), season: year)
        }
        validities["leaders-" + team] = response.validity.flatMap { first in games.validity.map { first.intersecting($0) } }
        return (try BDLNFLParse.leaders(response.rows, teamID: team, season: year, passesDefended: totals), min(response.date, games.date))
    }
    func seasonThreePointers(team: String, force: Bool) async throws -> NBALeaders { try await leaders(team: team, force: force) }
    func news(team: String, force: Bool) async throws -> [NBANewsItem] {
        try await NFLNewsProvider().news(team: team, force: force)
    }
    func box(game: String, force: Bool) async throws -> NBABoxScore {
        guard game.hasPrefix("bdl-nfl-"), let id = Int(game.dropFirst(8)) else { throw BDLError.invalidResponse }
        if client.sharedCacheNamespace != nil {
            let response = try await client.sharedBox(game: id, sport: .nfl, force: force)
            let value = try response.json["data"].array[0]
            let parsed = try BDLNFLParse.game(value["game"])
            let box = try BDLNFLParse.box(parsed, rows: value["rows"].array, teamStats: value["teamStats"].array)
            guard box.game.id == game else { throw LabStatsError.unavailable }
            observations["box-" + game] = response.date; validities["box-" + game] = response.validity
            return box
        }
        let response = try await client.request("/nfl/v1/games/\(id)", ttl: 20, force: force)
        let parsed = try BDLNFLParse.game(response.json["data"])
        guard parsed.id == game else { throw BDLError.invalidResponse }
        let stats = try await client.pages("/nfl/v1/stats?game_ids[]=\(id)&per_page=100", ttl: parsed.isFinal ? 3600 : 20, force: force)
        let comparisons = try await client.pages("/nfl/v1/team_stats?game_ids[]=\(id)&per_page=100", ttl: parsed.isFinal ? 3600 : 20, force: force)
        let box = try BDLNFLParse.box(parsed, rows: stats.rows, teamStats: comparisons.rows)
        observations["box-" + game] = min(response.date, stats.date, comparisons.date)
        return box
    }
}

extension BDLClient {
    static var forNFL: BDLClient {
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NFL_UI_FIXTURE"] != nil {
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [BDLNFLUIFixture.self]
            return BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0,
                             directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), credential: { "fixture" })
        }
        #endif
        return .shared
    }
}

#if HUB_NBA_PROTOTYPE && DEBUG
private nonisolated final class BDLNFLUIFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "api.balldontlie.io", url.path.hasPrefix("/nfl/v1/"),
              let source = ProcessInfo.processInfo.environment["NFL_UI_FIXTURE"], let data = source.data(using: .utf8),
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
