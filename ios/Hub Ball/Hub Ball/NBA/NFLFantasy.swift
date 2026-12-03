import Foundation

nonisolated enum NFLFantasyScoring: String, CaseIterable, Codable, Sendable {
    case ppr, halfPPR = "half_ppr", standard
    var title: String { self == .ppr ? "PPR" : self == .halfPPR ? "Half PPR" : "Standard" }
}

nonisolated struct NFLFantasyGame: Codable, Sendable {
    let id: Int
    let week: Int
    let teams: [String]
    let date: Date
    let state: String
}

nonisolated struct NFLFantasyWeek: Codable, Equatable, Sendable {
    let gameID: Int
    let teamID: String
    let played: Date
    let points: [String: Double]
    var provisional: Bool? = nil
    let collected: Date
}

nonisolated struct NFLFantasyPlayer: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let position: String
    var weeks: [Int: [NFLFantasyWeek]]
    var teamID: String { weeks.values.flatMap { $0 }.max { $0.played < $1.played }?.teamID ?? "" }
    func value(_ column: String, scoring: NFLFantasyScoring) -> Double? {
        if let week = Int(column) {
            guard let records = weeks[week], records.allSatisfy({ $0.points[scoring.rawValue] != nil }) else { return nil }
            return records.reduce(0) { $0 + ($1.points[scoring.rawValue] ?? 0) }
        }
        let reported = weeks.keys.compactMap { value(String($0), scoring: scoring) }
        guard !reported.isEmpty else { return nil }
        let total = reported.reduce(0, +)
        return column == "average" ? total / Double(reported.count) : total
    }
}

nonisolated struct NFLFantasySnapshot: Codable, Sendable {
    let season: Int
    let games: [NFLFantasyGame]
    let loadedWeeks: [Int]
    let expectedWeeks: [Int]
    let players: [NFLFantasyPlayer]
    var validity: LabStatsValidity? = nil
    var complete: Bool { Set(loadedWeeks) == Set(expectedWeeks) }
    func rows(team: NBATeam, scope: Int, position: String, search: String,
              scoring: NFLFantasyScoring, sort: String, ascending: Bool) -> [NFLFantasyPlayer] {
        let eligible = Set(LabSport.nfl.teams.filter { scope == 2 || (scope == 1 ? $0.conference == team.conference : $0.id == team.id) }.map(\.id))
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return players.filter { row in
            eligible.contains(row.teamID) && (position == "Players" ? row.position != "DST" : row.position == position) &&
            (query.isEmpty || (row.name + " " + (LabSport.nfl.team(row.teamID)?.fullName ?? "")).localizedCaseInsensitiveContains(query))
        }.sorted { lhs, rhs in
            let left = lhs.value(sort, scoring: scoring), right = rhs.value(sort, scoring: scoring)
            if let left, let right, left != right { return ascending ? left < right : left > right }
            if (left == nil) != (right == nil) { return left != nil }
            return lhs.name == rhs.name ? lhs.id < rhs.id : lhs.name < rhs.name
        }
    }
    func display(_ row: NFLFantasyPlayer, column: String, scoring: NFLFantasyScoring, fractionDigits: Int = 2) -> String {
        if let value = row.value(column, scoring: scoring) {
            let records = Int(column).map { row.weeks[$0] ?? [] } ?? Array(row.weeks.values.joined())
            return (records.contains { $0.provisional == true } ? "~" : "") + value.formatted(.number.precision(.fractionLength(fractionDigits)))
        }
        guard let week = Int(column) else { return "—" }
        // Only call a bye when a fully downloaded league schedule has no game.
        let teamWeeks = Set(games.filter { $0.teams.contains(row.teamID) }.map(\.week))
        if row.weeks[week] == nil, teamWeeks.count == 17, !teamWeeks.contains(week) { return "BYE" }
        return "—"
    }
}

nonisolated struct NFLFantasyLiveGame: Sendable {
    let game: NFLFantasyGame
    let finalObserved: Date?
    let observed: Date
    let players: [NFLFantasyPlayer]

    static func parse(_ document: NBAJSON, season: Int, now: Date) throws -> [Self] {
        let part = document["sections"]["fantasy-live"]
        guard let deadline = NBAParse.date(part["usableUntil"].string), deadline > now else { throw BDLError.invalidResponse }
        var seen = Set<Int>()
        return try part["data"].array.map { item in
            guard let game = try NFLFantasyParse.games([item["game"]], season: season).first,
                  seen.insert(game.id).inserted, let observed = NBAParse.date(item["observed"].string),
                  observed <= now.addingTimeInterval(5), case .array = item["rows"] else { throw BDLError.invalidResponse }
            let final = NBAParse.date(item["finalObservedAt"].string)
            guard (game.state == "final") == (final != nil) else { throw BDLError.invalidResponse }
            let players = try NFLFantasyParse.players(item["rows"].array, season: season, week: game.week, games: [game])
            return Self(game: game, finalObserved: final, observed: observed, players: players)
        }
    }
}

extension NFLFantasySnapshot {
    nonisolated func including(_ updates: [NFLFantasyLiveGame]) -> Self {
        guard !updates.isEmpty else { return self }
        var playersByID = Dictionary(uniqueKeysWithValues: players.map { ($0.id, $0) })
        var gamesByID = Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0) })
        for update in updates {
            let game = update.game
            if let prior = gamesByID[game.id], prior.week != game.week || prior.teams != game.teams { continue }
            if gamesByID[game.id]?.state == "final", update.finalObserved == nil { continue }
            gamesByID[game.id] = game
            for estimate in update.players {
                guard var record = estimate.weeks[game.week]?.first else { continue }
                var player = playersByID[estimate.id] ?? NFLFantasyPlayer(id: estimate.id, name: estimate.name, position: estimate.position, weeks: [:])
                var week = player.weeks[game.week] ?? []
                if let official = week.first(where: { $0.gameID == game.id }),
                   official.collected >= (update.finalObserved ?? update.observed) { continue }
                record.provisional = true
                week.removeAll { $0.gameID == game.id }
                week.append(record)
                player.weeks[game.week] = week
                playersByID[player.id] = player
            }
        }
        return Self(season: season, games: Array(gamesByID.values), loadedWeeks: loadedWeeks, expectedWeeks: expectedWeeks,
                    players: Array(playersByID.values), validity: validity)
    }
}

/// Project the verbose scoring definitions once at the boundary. Never invent
/// zeroes or combine team defense with individual players' fantasy points.
nonisolated enum NFLFantasyParse {
    static func games(_ rows: [NBAJSON], season: Int) throws -> [NFLFantasyGame] {
        var seen = Set<Int>()
        return try rows.map { row in
            guard Int(row["season"].string) == season, !row["postseason"].bool,
                  let id = Int(row["id"].string), id > 0, seen.insert(id).inserted,
                  let week = Int(row["week"].string), (1...18).contains(week),
                  let date = NBAParse.date(row["date"].string) else { throw BDLError.invalidResponse }
            let home = try BDLNFLParse.team(row["home_team"]).id, away = try BDLNFLParse.team(row["visitor_team"]).id
            guard home != away else { throw BDLError.invalidResponse }
            return NFLFantasyGame(id: id, week: week, teams: [home, away], date: date, state: row["status_state"].string)
        }
    }
    static func players(_ rows: [NBAJSON], season: Int, week: Int, games: [NFLFantasyGame]) throws -> [NFLFantasyPlayer] {
        var result: [String: NFLFantasyPlayer] = [:]
        var seen: [String: NFLFantasyWeek] = [:]
        for row in rows {
            let team = try BDLNFLParse.team(row["team"])
            let position = row["position"].string.uppercased()
            guard Int(row["season"].string) == season, Int(row["week"].string) == week,
                  let gameID = Int(row["game"]["id"].string),
                  let game = games.first(where: { $0.id == gameID && $0.week == week && $0.teams.contains(team.id) }),
                  let collected = NBAParse.date(row["collected_at"].string),
                  ["QB", "RB", "WR", "TE", "K", "DST"].contains(position) else { throw BDLError.invalidResponse }
            // Some feeds can prepopulate a future game's row. A scheduled zero
            // is not a played week and must not lower a player's average.
            guard ["final", "in_progress"].contains(game.state) else { continue }
            let id: String, name: String
            if position == "DST" {
                guard !row["player"].exists else { throw BDLError.invalidResponse }
                id = "dst-" + team.id; name = team.abbreviation + " D/ST"
            } else {
                guard let number = Int(row["player"]["id"].string), number > 0 else { throw BDLError.invalidResponse }
                id = "bdl-nfl-\(number)"
                name = [row["player"]["first_name"].string, row["player"]["last_name"].string].filter { !$0.isEmpty }.joined(separator: " ")
                guard !name.isEmpty else { throw BDLError.invalidResponse }
            }
            var points: [String: Double] = [:]
            for score in row["fantasy_points"].array {
                let key = score["scoring_format"]["key"].string
                guard NFLFantasyScoring(rawValue: key) != nil else { continue }
                guard Int(score["scoring_format"]["season"].string) == season,
                      let value = score["total_points"].number, value.isFinite, points[key] == nil else { throw BDLError.invalidResponse }
                points[key] = value
            }
            guard !points.isEmpty else { throw BDLError.invalidResponse }
            let record = NFLFantasyWeek(gameID: gameID, teamID: team.id, played: game.date, points: points, collected: collected)
            let identity = "\(id):\(gameID)"
            if let prior = seen[identity] {
                guard prior == record else { throw BDLError.invalidResponse }
                continue
            }
            seen[identity] = record
            var player = result[id] ?? NFLFantasyPlayer(id: id, name: name, position: position, weeks: [:])
            player.weeks[week, default: []].append(record)
            result[id] = player
        }
        return result.values.sorted { $0.id < $1.id }
    }
    static func snapshot(season: Int, games: [NFLFantasyGame], expected: [Int], weeks: [Int: [NFLFantasyPlayer]]) -> NFLFantasySnapshot {
        var players: [String: NFLFantasyPlayer] = [:]
        for week in weeks.keys.sorted() {
            for row in weeks[week] ?? [] {
                var player = NFLFantasyPlayer(id: row.id, name: row.name, position: row.position, weeks: players[row.id]?.weeks ?? [:])
                player.weeks[week] = row.weeks[week]
                players[row.id] = player
            }
        }
        return .init(season: season, games: games, loadedWeeks: weeks.keys.sorted(), expectedWeeks: expected,
                     players: players.values.sorted { $0.id < $1.id })
    }
}

actor NFLFantasyProvider {
    static let shared = NFLFantasyProvider(client: .forNFL)
    private let client: BDLClient
    nonisolated var snapshotCacheNamespace: String? { client.sharedCacheNamespace }
    private let season: Int
    private let directory: URL?
    private let now: @Sendable () -> Date
    private struct SavedWeek: Codable { let date: Date; let players: [NFLFantasyPlayer]; var validity: LabStatsValidity? = nil }
    init(client: BDLClient, season: Int = BDLNFLParse.season(), directory: URL? = nil, now: @escaping @Sendable () -> Date = { .now }) {
        self.client = client; self.season = season; self.directory = directory; self.now = now
    }
    func fetch(force: Bool, progress: @escaping @Sendable (NFLFantasySnapshot) async -> Void = { _ in }) async throws -> NFLFantasySnapshot {
        // Keep the caller's cancellation instead of creating an unstructured
        // season download. BDLClient coalesces individual requests across teams.
        try await download(force: force, progress: progress)
    }
    private func download(force: Bool, progress: @escaping @Sendable (NFLFantasySnapshot) async -> Void) async throws -> NFLFantasySnapshot {
        let response = try await client.pages("/nfl/v1/games?seasons[]=\(season)&season_types[]=2&per_page=100", ttl: 300, force: force)
        var validity = response.validity
        let games = try NFLFantasyParse.games(response.rows, season: season)
        guard !games.isEmpty else { throw BDLError.invalidResponse }
        let expected = Set(games.filter { $0.date <= now() && ["final", "in_progress"].contains($0.state) }.map(\.week)).sorted()
        let recent = Set(expected.suffix(2))
        var weeks: [Int: [NFLFantasyPlayer]] = [:]
        // Latest results become useful first on a fresh installation. Publish a
        // progress snapshot only when the caller has no previous complete feed.
        for week in expected.reversed() {
            try Task.checkCancellation()
            let cache = NBAFileCache(name: client.cacheName("nba-nfl-fantasy-week-v1-\(season)-\(week).json"), directory: directory)
            let ttl: TimeInterval = recent.contains(week) ? 300 : 86400
            if !force, let data = await cache.read(), let saved = try? JSONDecoder().decode(SavedWeek.self, from: data),
               (0..<ttl).contains(now().timeIntervalSince(saved.date)),
               client.sharedCacheNamespace == nil || saved.validity?.isUsable(at: now()) == true {
                if let value = saved.validity { validity = validity.map { $0.intersecting(value) } ?? value }
                weeks[week] = saved.players
            } else {
                let page = try await client.pages("/nfl/v1/fantasy/weekly_stats?season=\(season)&week=\(week)&per_page=100", ttl: ttl, force: force)
                let players = try NFLFantasyParse.players(page.rows, season: season, week: week, games: games)
                weeks[week] = players
                if let value = page.validity { validity = validity.map { $0.intersecting(value) } ?? value }
                await cache.write(try JSONEncoder().encode(SavedWeek(date: page.validity?.fetched ?? now(), players: players, validity: page.validity)))
            }
            var update = NFLFantasyParse.snapshot(season: season, games: games, expected: expected, weeks: weeks)
            update.validity = validity
            await progress(update)
        }
        var result = NFLFantasyParse.snapshot(season: season, games: games, expected: expected, weeks: weeks)
        result.validity = validity
        return result
    }
}
