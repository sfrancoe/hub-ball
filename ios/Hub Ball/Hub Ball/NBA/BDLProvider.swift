import Foundation

actor BDLProvider: NBADataProvider {
    static let shared = BDLProvider()
    let client: BDLClient
    nonisolated var snapshotCacheNamespace: String? { client.sharedCacheNamespace.map { $0 + "nba-" } }
    private var observations: [String: Date] = [:]
    private var validities: [String: LabStatsValidity] = [:]
    func validityAt(_ resource: String) -> LabStatsValidity? { validities[resource] }
    private struct StreakHistory: Sendable {
        var games: [NBAGame] = []
        var date = Date.distantFuture
        var validity: LabStatsValidity?
    }
    private var streakHistory: (signature: String, checked: Date, value: StreakHistory)?
    private var streakFlight: Task<StreakHistory, Error>?
    private var knownGames: [String: NBAGame] = [:]
    private var leaderTask: Task<(NBALeaders, Date), Error>?
    private var savedLeaders: (NBALeaders, Date)?
    private var selectedLeaderTasks: [String: Task<(NBALeaders, Date, Date), Error>] = [:]
    private var savedSelectedLeaders: [String: (NBALeaders, Date, Date)] = [:]
    init(client: BDLClient = .shared) { self.client = client }
    func observedAt(_ resource: String) -> Date? { observations[resource] }
    func cancelPending() async {
        streakFlight?.cancel()
        leaderTask?.cancel()
        for task in selectedLeaderTasks.values { task.cancel() }
        await client.cancelPending(sport: "nba")
    }
    private func remember(_ games: [NBAGame]) {
        for game in games { knownGames[game.id] = game }
        if knownGames.count > 3000 { knownGames = Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0) }) }
    }
    private func scheduleRoute(team: String) throws -> String {
        guard let id = BDLParse.teamIDs.first(where: { $0.value == team })?.key else { throw BDLError.invalidResponse }
        return "/nba/v1/games?team_ids[]=\(id)&seasons[]=\(BDLParse.season())&per_page=100"
    }
    private func parsedSchedule(_ rows: [NBAJSON], team: String) throws -> NBASchedule {
        let games = try rows.map(BDLParse.game).sorted { $0.date < $1.date }
        guard games.allSatisfy({ $0.home.teamID == team || $0.away.teamID == team }) else { throw BDLError.invalidResponse }
        remember(games)
        return NBASchedule(season: BDLParse.seasonLabel(BDLParse.season()), games: games)
    }
    func cachedSchedule(team: String) async throws -> (value: NBASchedule, date: Date)? {
        let route = try scheduleRoute(team: team)
        guard let saved = try await client.cachedPages(route, maxAge: 7 * 86400) else { return nil }
        return (try parsedSchedule(saved.rows, team: team), saved.date)
    }
    func schedule(team: String, force: Bool) async throws -> NBASchedule {
        let route = try scheduleRoute(team: team)
        await client.cancelOtherSchedules(except: route)
        let response = try await client.pages(route, ttl: 300, force: force)
        let schedule = try parsedSchedule(response.rows, team: team)
        observations["schedule-" + team] = response.date
        validities["schedule-" + team] = response.validity
        return schedule
    }
    func scoreboard(force: Bool) async throws -> [NBAGame] { try await scoreboard(on: Date(), force: force) }
    func scoreboard(on date: Date, force: Bool) async throws -> [NBAGame] {
        let start = Calendar.current.startOfDay(for: date), end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        let days = Set([BDLParse.day(start), BDLParse.day(end.addingTimeInterval(-1))]).sorted()
        var games: [NBAGame] = []; var observed = Date.distantFuture
        var validity: LabStatsValidity?
        for day in days {
            let response = try await client.pages("/nba/v1/games?dates[]=\(day)&per_page=100", ttl: 20, force: force)
            games += try response.rows.map(BDLParse.game); observed = min(observed, response.date)
            if let metadata = response.validity { validity = validity.map { $0.intersecting(metadata) } ?? metadata }
        }
        games = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { _, newer in newer }).values
            .filter { $0.date >= start && $0.date < end }.sorted { $0.date < $1.date }
        remember(games); observations["games-" + String(Int(start.timeIntervalSince1970))] = observed
        validities["games-" + String(Int(start.timeIntervalSince1970))] = validity
        return games
    }
    /// Disk/memory only: publish saved league standings before request pacing.
    func cachedStandings() async throws -> (value: [NBAStanding], date: Date)? {
        guard let saved = try await client.cachedPages("/nba/v1/standings?season=\(BDLParse.season())", maxAge: 7 * 86400) else { return nil }
        return (try BDLParse.standings(saved.rows), saved.date)
    }
    func standings(force: Bool) async throws -> [NBAStanding] {
        let result = try await client.pages("/nba/v1/standings?season=\(BDLParse.season())", ttl: 300, force: force)
        let rows = try BDLParse.standings(result.rows)
        validities["standings"] = result.validity
        if client.sharedCacheNamespace != nil {
            let history = try await sharedStreakHistory(rows, force: force)
            observations["standings"] = min(result.date, history.date)
            if let validity = history.validity {
                validities["standings"] = result.validity.map { $0.intersecting(validity) } ?? validity
            }
            return BDLParse.withStreaks(rows, games: history.games)
        }
        if client.usesSharedStats { observations["standings"] = result.date; return rows }
        // One shared paginated season request supplies streaks for every team.
        // Keep valid standings if the independent game history is unavailable.
        do {
            let history = try await client.pages("/nba/v1/games?seasons[]=\(BDLParse.season())&postseason=false&per_page=100", ttl: 900, force: force)
            let games = try history.rows.map(BDLParse.game)
            try Task.checkCancellation()
            observations["standings"] = min(result.date, history.date)
            return BDLParse.withStreaks(rows, games: games)
        } catch is CancellationError { throw CancellationError() }
        catch {
            observations["standings"] = result.date
            return rows
        }
    }
    // Static delivery publishes team schedules, not the legacy league-history
    // endpoint. Read those existing files with bounded concurrency; no upstream
    // API calls. A failed team does not hide healthy standings or other streaks.
    private func sharedStreakHistory(_ rows: [NBAStanding], force: Bool) async throws -> StreakHistory {
        let signature = rows.sorted { $0.id < $1.id }.map { "\($0.id):\($0.wins):\($0.losses)" }.joined(separator: ",")
        if !force, let saved = streakHistory, saved.signature == signature,
           (0..<300).contains(Date().timeIntervalSince(saved.checked)) { return saved.value }
        if let streakFlight { return try await streakFlight.value }
        let routes = try rows.map { try scheduleRoute(team: $0.id) }
        let task = Task { [client] in
            try await HubStatsTransport.$currentScreen.withValue(nil) {
                try await withThrowingTaskGroup(of: StreakHistory.self) { group in
                    var next = routes.makeIterator()
                    func enqueue(_ route: String) {
                        group.addTask {
                            do {
                                let page: (rows: [NBAJSON], date: Date, validity: LabStatsValidity?)
                                if !force, let saved = try await client.cachedPages(route, maxAge: 300) { page = saved }
                                else { page = try await client.pages(route, ttl: 300, force: force) }
                                let games = try page.rows.filter { !$0["postseason"].bool }.map(BDLParse.game)
                                return StreakHistory(games: games, date: page.date, validity: page.validity)
                            } catch {
                                if APIError.isCancellation(error) { throw CancellationError() }
                                return StreakHistory()
                            }
                        }
                    }
                    for _ in 0..<4 { if let route = next.next() { enqueue(route) } }
                    var history = StreakHistory()
                    while let part = try await group.next() {
                        history.games += part.games
                        history.date = min(history.date, part.date)
                        if let value = part.validity { history.validity = history.validity.map { $0.intersecting(value) } ?? value }
                        if let route = next.next() { enqueue(route) }
                    }
                    return history
                }
            }
        }
        streakFlight = task
        defer { streakFlight = nil }
        let history = try await task.value
        try Task.checkCancellation()
        streakHistory = (signature, Date(), history)
        return history
    }

    func stats(team: String, force: Bool) async throws -> [NBAStat] { [] }
    func cachedLeaders() async throws -> (value: NBALeaders, date: Date)? {
        if client.usesSharedStats || client.sharedCacheNamespace != nil { return nil }
        if let saved = savedLeaders, (0..<(7 * 86400)).contains(Date().timeIntervalSince(saved.1)) {
            return (saved.0, saved.1)
        }
        let year = BDLParse.season()
        guard let averages = try await client.cachedPages("/nba/v1/season_averages/general?season=\(year)&season_type=regular&type=base&per_page=100", maxAge: 7 * 86400),
              let players = try await client.cachedPages("/nba/v1/players/active?per_page=100", maxAge: 7 * 86400) else { return nil }
        return (try BDLParse.leaders(averages.rows, players: players.rows, season: year), min(averages.date, players.date))
    }
    func leaders(team: String?, force: Bool) async throws -> NBALeaders {
        if let team, !client.usesSharedStats { return try await selectedLeaders(team: team, force: force) }
        let feed: NBALeaders; let date: Date
        if client.usesSharedStats || client.sharedCacheNamespace != nil {
            // Always project the current composite Home, including after pull refresh.
            // The transport coalesces reads; this legacy one-hour parsed cache must not win.
            let year = BDLParse.season()
            let averages = try await client.pages("/nba/v1/season_averages/general?season=\(year)&season_type=regular&type=base&per_page=100", ttl: 3600, force: force)
            let players = try await client.pages("/nba/v1/players/active?per_page=100", ttl: 86400, force: false)
            guard let a = averages.validity, let p = players.validity else { throw LabStatsError.unavailable }
            if client.usesSharedStats, a != p { throw LabStatsError.unavailable }
            let metadata = client.usesSharedStats ? a : a.intersecting(p)
            let parsed = try BDLParse.leaders(averages.rows, players: players.rows, season: year)
            let identities = try players.rows.map { row in
                let player = try BDLPlayer(row)
                return NBAProfileIdentity(id: "bdl-\(player.id)", name: player.name, teamID: try BDLParse.teamID(row["team"]))
            }
            feed = NBALeaders(season: parsed.season, categories: parsed.categories, profilePlayers: identities)
            date = metadata.fetched; validities["leaders"] = metadata
        } else if !force, let saved = savedLeaders, Date().timeIntervalSince(saved.1) < 3600 {
            (feed, date) = saved
        } else if let task = leaderTask { (feed, date) = try await task.value }
        else {
            let task = Task { [client] in
                let year = BDLParse.season()
                let averages = try await client.pages("/nba/v1/season_averages/general?season=\(year)&season_type=regular&type=base&per_page=100", ttl: 3600, force: force)
                let players = try await client.pages("/nba/v1/players/active?per_page=100", ttl: 86400, force: force)
                return (try BDLParse.leaders(averages.rows, players: players.rows, season: year), averages.date)
            }
            leaderTask = task
            do { (feed, date) = try await task.value; savedLeaders = (feed, date); leaderTask = nil }
            catch { leaderTask = nil; throw error }
        }
        observations["leaders"] = date
        guard let team else { return feed }
        return NBALeaders(season: feed.season, categories: feed.categories.map {
            NBALeaderCategory(id: $0.id, label: $0.label, abbreviation: $0.abbreviation, leaders: $0.leaders.filter { $0.teamID == team })
        }, profilePlayers: feed.profilePlayers?.filter { $0.teamID == team })
    }
    func seasonThreePointers(team: String, force: Bool) async throws -> NBALeaders {
        try await leaders(team: team, force: force)
    }
    nonisolated static func selectedAveragesRoute(playerIDs: [Int]) -> String {
        let players = playerIDs.sorted().map { "&player_ids[]=\($0)" }.joined()
        return "/nba/v1/season_averages/general?season=\(BDLParse.season())&season_type=regular&type=base&per_page=100" + players
    }
    nonisolated private static func selectedPlayerIDs(_ rows: [NBAJSON], team: String) throws -> [Int] {
        let ids = try rows.map { row -> Int in
            guard let id = Int(row["id"].string), id > 0, try BDLParse.teamID(row["team"]) == team else { throw BDLError.invalidResponse }
            return id
        }
        guard !ids.isEmpty, ids.count <= 100, Set(ids).count == ids.count else { throw BDLError.invalidResponse }
        return ids.sorted()
    }
    nonisolated private static func selectedFeed(_ rows: [NBAJSON], players: [NBAJSON], ids: [Int], team: String) throws -> NBALeaders {
        let allowed = Set(ids)
        guard rows.allSatisfy({ Int($0["player"]["id"].string).map(allowed.contains) == true }) else { throw BDLError.invalidResponse }
        let feed = try BDLParse.leaders(rows, players: players, season: BDLParse.season())
        return NBALeaders(season: feed.season, categories: feed.categories.map {
            NBALeaderCategory(id: $0.id, label: $0.label, abbreviation: $0.abbreviation, leaders: $0.leaders.filter { $0.teamID == team })
        })
    }
    func cachedLeaders(team: String) async throws -> (value: NBALeaders, date: Date)? {
        guard !client.usesSharedStats, client.sharedCacheNamespace == nil else { return nil }
        if let saved = savedSelectedLeaders[team], (0..<(7 * 86400)).contains(Date().timeIntervalSince(saved.1)) { return (saved.0, saved.1) }
        guard let players = try await client.cachedPages(BDLPlayers.rosterRoute(teamID: team), maxAge: 7 * 86400) else { return nil }
        let ids = try Self.selectedPlayerIDs(players.rows, team: team)
        guard let averages = try await client.cachedPages(Self.selectedAveragesRoute(playerIDs: ids), maxAge: 7 * 86400) else { return nil }
        return (try Self.selectedFeed(averages.rows, players: players.rows, ids: ids, team: team), min(averages.date, players.date))
    }
    private func selectedLeaders(team: String, force: Bool) async throws -> NBALeaders {
        if client.sharedCacheNamespace != nil {
            let players = try await client.pages(BDLPlayers.rosterRoute(teamID: team), ttl: 86400, force: force)
            let ids = try Self.selectedPlayerIDs(players.rows, team: team)
            let averages = try await client.pages(Self.selectedAveragesRoute(playerIDs: ids), ttl: 3600, force: force)
            guard let p = players.validity, let a = averages.validity else { throw LabStatsError.unavailable }
            validities["leaders-" + team] = p.intersecting(a)
            observations["leaders-" + team] = min(players.date, averages.date)
            return try Self.selectedFeed(averages.rows, players: players.rows, ids: ids, team: team)
        }
        let result: (NBALeaders, Date, Date)
        if !force, let saved = savedSelectedLeaders[team], saved.2 > Date() { result = saved }
        else if !force, let saved = savedLeaders, (0..<3600).contains(Date().timeIntervalSince(saved.1)) {
            result = (NBALeaders(season: saved.0.season, categories: saved.0.categories.map {
                NBALeaderCategory(id: $0.id, label: $0.label, abbreviation: $0.abbreviation, leaders: $0.leaders.filter { $0.teamID == team })
            }), saved.1, saved.1.addingTimeInterval(3600))
        } else if let task = selectedLeaderTasks[team] { result = try await task.value }
        else {
            let task = Task { [client] in
                let players = try await client.pages(BDLPlayers.rosterRoute(teamID: team), ttl: 86400, force: force)
                let ids = try Self.selectedPlayerIDs(players.rows, team: team)
                let averages = try await client.pages(Self.selectedAveragesRoute(playerIDs: ids), ttl: 3600, force: force)
                let feed = try Self.selectedFeed(averages.rows, players: players.rows, ids: ids, team: team)
                return (feed, min(players.date, averages.date), min(players.date.addingTimeInterval(86400), averages.date.addingTimeInterval(3600)))
            }
            selectedLeaderTasks[team] = task
            do { result = try await task.value; savedSelectedLeaders[team] = result; selectedLeaderTasks[team] = nil }
            catch { selectedLeaderTasks[team] = nil; throw error }
        }
        observations["leaders-" + team] = result.1
        return result.0
    }
    func news(team: String, force: Bool) async throws -> [NBANewsItem] {
        // News is explicitly independent of the statistical provider and uses public RSS.
        guard let resolved = LabSport.nba.team(team) else { throw BDLError.invalidResponse }
        return try await LabPressProvider().nationalRSS(team: resolved, force: force)
    }
    func box(game: String, force: Bool) async throws -> NBABoxScore {
        guard game.hasPrefix("bdl-"), let id = Int(game.dropFirst(4)) else { throw BDLError.invalidResponse }
        if client.sharedCacheNamespace != nil {
            let response = try await client.sharedBox(game: id, sport: .nba, force: force)
            let value = try response.json["data"].array[0]
            let box = try BDLParse.box(value["game"], lineups: value["lineups"].array)
            guard box.game.id == game else { throw LabStatsError.unavailable }
            observations["box-" + game] = response.date; validities["box-" + game] = response.validity
            return box
        }
        var known = knownGames[game]
        if known == nil {
            let result = try await client.request("/nba/v1/games/\(id)", ttl: 20, force: force)
            known = try BDLParse.game(result.json["data"])
        }
        guard let known else { throw BDLError.invalidResponse }
        let result = try await client.request("/nba/v1/box_scores?date=\(BDLParse.day(known.date))", ttl: known.isFinal ? 3600 : 20, force: force)
        guard let row = try result.json["data"].array.first(where: { $0["id"].string == String(id) }) else { throw BDLError.invalidResponse }
        // Starter labels are optional: a lineup outage must not hide a valid box score.
        let lineups = try? await client.pages("/nba/v1/lineups?game_ids[]=\(id)&per_page=100", ttl: 3600, force: force)
        let box = try BDLParse.box(row, lineups: lineups?.rows ?? [])
        try Task.checkCancellation()
        remember([box.game]); observations["box-" + game] = result.date
        return box
    }
}
