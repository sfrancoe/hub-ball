import Foundation

actor BDLNHLProvider: NBADataProvider {
    static let shared = BDLNHLProvider(client: .forNHL, players: .forLab)
    let client: BDLClient
    nonisolated var snapshotCacheNamespace: String? { client.sharedCacheNamespace.map { $0 + "nhl-" } }
    private var validities: [String: LabStatsValidity] = [:]
    func validityAt(_ resource: String) -> LabStatsValidity? { validities[resource] }
    let players: NHLPlayers
    let year: Int
    private let calendar: Calendar
    private var observations: [String: Date] = [:]
    init(client: BDLClient = .shared, players: NHLPlayers? = nil, season: Int = BDLNHLParse.season(), calendar: Calendar = .current) {
        self.client = client; self.players = players ?? NHLPlayers(client: client, season: season); year = season; self.calendar = calendar
    }
    func observedAt(_ key: String) -> Date? { observations[key] }
    func cancelPending() async { await players.cancelPending(); await client.cancelPending(sport: "nhl") }
    private func route(_ team: String) throws -> String { "/nhl/v1/games?team_ids[]=\(try BDLNHLParse.providerID(team))&seasons[]=\(year)&per_page=100" }
    private func parseSchedule(_ rows: [NBAJSON], team: String) throws -> NBASchedule {
        guard rows.allSatisfy({ Int($0["season"].string) == year }) else { throw BDLError.invalidResponse }
        let games = try rows.map { try BDLNHLParse.game($0) }.sorted { $0.date < $1.date }
        guard Set(games.map(\.id)).count == games.count, games.allSatisfy({ $0.home.teamID == team || $0.away.teamID == team }) else { throw BDLError.invalidResponse }
        return NBASchedule(season: BDLNHLParse.seasonLabel(year), games: games)
    }
    func cachedSchedule(team: String) async throws -> (value: NBASchedule, date: Date)? {
        guard let saved = try await client.cachedPages(route(team), maxAge: 7 * 86400) else { return nil }
        return (try parseSchedule(saved.rows, team: team), saved.date)
    }
    func schedule(team: String, force: Bool) async throws -> NBASchedule {
        let r = try await client.pages(route(team), ttl: 20, force: force)
        validities["schedule-" + team] = r.validity
        let result = try parseSchedule(r.rows, team: team); observations["schedule-" + team] = r.date; return result
    }
    func scoreboard(force: Bool) async throws -> [NBAGame] { try await scoreboard(on: .now, force: force) }
    func scoreboard(on date: Date, force: Bool) async throws -> [NBAGame] {
        let start = calendar.startOfDay(for: date), end = calendar.date(byAdding: .day, value: 1, to: start)!
        // NHL dates are arena/North-American game dates, not UTC dates. Query the
        // surrounding dates and filter by the supplied UTC start instant.
        let days = Set([-1,0,1].map { BDLNFLParse.day(start.addingTimeInterval(Double($0) * 86400)) }).sorted()
        var games: [NBAGame] = [], observed = Date.distantFuture
        var validity: LabStatsValidity?
        for day in days {
            let r = try await client.pages("/nhl/v1/games?dates[]=\(day)&per_page=100", ttl: 20, force: force)
            if let value = r.validity { validity = validity.map { $0.intersecting(value) } ?? value }
            games += try r.rows.map { try BDLNHLParse.game($0) }; observed = min(observed, r.date)
        }
        observations["games-" + String(Int(start.timeIntervalSince1970))] = observed
        validities["games-" + String(Int(start.timeIntervalSince1970))] = validity
        return Dictionary(games.map { ($0.id,$0) }, uniquingKeysWith: { _, b in b }).values.filter { $0.date >= start && $0.date < end }.sorted { $0.date < $1.date }
    }
    /// Disk/memory only: publish saved league standings before request pacing.
    func cachedStandings() async throws -> (value: [NBAStanding], date: Date)? {
        guard let saved = try await client.cachedPages("/nhl/v1/standings?season=\(year)", maxAge: 7 * 86400) else { return nil }
        return (try BDLNHLParse.standings(saved.rows, season: year), saved.date)
    }
    func standings(force: Bool) async throws -> [NBAStanding] {
        let r = try await client.pages("/nhl/v1/standings?season=\(year)", ttl: 300, force: force)
        validities["standings"] = r.validity
        let value = try BDLNHLParse.standings(r.rows, season: year); observations["standings"] = r.date; return value
    }
    func stats(team: String, force: Bool) async throws -> [NBAStat] {
        let r = try await client.pages("/nhl/v1/teams/\(try BDLNHLParse.providerID(team))/season_stats?season=\(year)&postseason=false", ttl: 3600, force: force)
        validities["stats-" + team] = r.validity
        observations["stats-" + team] = r.date
        return r.rows.map { NBAStat(id: $0["name"].string, label: $0["name"].string.replacingOccurrences(of: "_", with: " "), display: $0["value"].string, value: $0["value"].number) }
    }
    func cachedLeaders(team: String) async -> (value: NBALeaders, date: Date)? {
        guard let r = await players.cachedLeague() else { return nil }; return (BDLNHLParse.leaders(r, team: team, season: year), r.date)
    }
    func leaders(team: String?, force: Bool) async throws -> NBALeaders {
        let r = try await players.league(force: force); observations["leaders" + (team.map { "-" + $0 } ?? "")] = r.date
        validities["leaders" + (team.map { "-" + $0 } ?? "")] = r.validity
        return BDLNHLParse.leaders(r, team: team, season: year)
    }
    func homeLeaders(team: String, force: Bool, progress: @escaping @Sendable (NBALeaders, Date, LabStatsValidity?) async -> Void) async throws -> NBALeaders {
        let year = year
        let r = try await players.league(force: force) { update in
            await progress(BDLNHLParse.leaders(update, team: team, season: year), update.date, update.validity)
        }
        observations["leaders-" + team] = r.date
        validities["leaders-" + team] = r.validity
        return BDLNHLParse.leaders(r, team: team, season: year)
    }
    func conferenceLeaders(_ conference: String, force: Bool) async throws -> NBALeaders {
        let r = try await players.league(force: force); observations["leaders"] = r.date
        validities["leaders"] = r.validity
        return BDLNHLParse.leaders(r, conference: conference, season: year)
    }
    func seasonThreePointers(team: String, force: Bool) async throws -> NBALeaders { try await leaders(team: team, force: force) }
    func news(team: String, force: Bool) async throws -> [NBANewsItem] { try await NHLNewsProvider().news(team: team, force: force) }
    func box(game: String, force: Bool) async throws -> NBABoxScore {
        guard game.hasPrefix("bdl-nhl-"), let id = Int(game.dropFirst(8)) else { throw BDLError.invalidResponse }
        if client.sharedCacheNamespace != nil {
            let response = try await client.sharedBox(game: id, sport: .nhl, force: force)
            let value = try response.json["data"].array[0]
            let parsed = try BDLNHLParse.game(value["game"], periods: value["periods"].array)
            let box = try BDLNHLParse.box(parsed, rows: value["rows"].array, detail: value["game"])
            guard box.game.id == game else { throw LabStatsError.unavailable }
            observations["box-" + game] = response.date; validities["box-" + game] = response.validity
            return box
        }
        let r = try await client.pages("/nhl/v1/games?game_ids[]=\(id)&per_page=100", ttl: 20, force: force)
        guard r.rows.count == 1, let row = r.rows.first, Int(row["id"].string) == id else { throw BDLError.invalidResponse }
        let box = try await client.pages("/nhl/v1/box_scores?game_ids[]=\(id)&per_page=100", ttl: 20, force: force)
        let periods = try await client.pages("/nhl/v1/team_period_stats?game_ids[]=\(id)&per_page=100", ttl: 20, force: force)
        let parsed = try BDLNHLParse.game(row, periods: periods.rows)
        let result = try BDLNHLParse.box(parsed, rows: box.rows, detail: row)
        observations["box-" + game] = min(r.date, box.date, periods.date); return result
    }
}

extension BDLClient {
    static var forNHL: BDLClient {
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NHL_UI_FIXTURE"] != nil {
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [BDLNHLUIFixture.self]
            return BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0,
                             directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), credential: { "fixture" })
        }
        #endif
        return .shared
    }
}

#if HUB_NBA_PROTOTYPE && DEBUG
private nonisolated final class BDLNHLUIFixture: URLProtocol, @unchecked Sendable {
    private let state = NSLock()
    private var cancelled = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "api.balldontlie.io", url.path.hasPrefix("/nhl/v1/"),
              let source = ProcessInfo.processInfo.environment["NHL_UI_FIXTURE"], let data = source.data(using: .utf8),
              let routes = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = routes[url.path + (url.query.map { "?" + ($0.removingPercentEncoding ?? $0) } ?? "")] ?? routes[url.path],
              let response = try? JSONSerialization.data(withJSONObject: payload) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)); return
        }
        let delayed = ProcessInfo.processInfo.environment["NHL_UI_DELAY_TYPE"].map { key in
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "type" && $0.value == key } == true
        } ?? false
        DispatchQueue.global().asyncAfter(deadline: .now() + (delayed ? 20 : 0)) { [self] in
            guard !state.withLock({ cancelled }) else { return }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: response); client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { state.withLock { cancelled = true } }
}
#endif
