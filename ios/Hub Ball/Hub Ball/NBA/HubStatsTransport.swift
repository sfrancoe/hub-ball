import Foundation
import CryptoKit

/// Explicit bundle-scoped shared delivery, independent of StatsPilot.
nonisolated enum HubStatsConfiguration {
    static var enabled: Bool {
        enabledFor(bundleIdentifier: Bundle.main.bundleIdentifier,
                   sharedOrigin: Bundle.main.object(forInfoDictionaryKey: "HUB_SHARED_STATS_ORIGIN") as? String)
    }
    static func enabledFor(bundleIdentifier: String?, sharedOrigin: String?) -> Bool {
        #if HUB_FOUR_SPORTS
        return bundleIdentifier == "com.sfrancoe.HubBall"
            && sharedOrigin.flatMap(validatedOrigin) != nil
        #elseif HUB_NBA_PROTOTYPE
        return bundleIdentifier == "com.sfrancoe.HubBall.NBALab"
            && sharedOrigin.flatMap(validatedOrigin) != nil
        #else
        return false
        #endif
    }
    static var origin: URL? {
        guard enabled, let raw = Bundle.main.object(forInfoDictionaryKey: "HUB_SHARED_STATS_ORIGIN") as? String else { return nil }
        return validatedOrigin(raw)
    }
    static func validatedOrigin(_ raw: String) -> URL? {
        guard let url = URL(string: raw), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.path) else { return nil }
        if url.scheme == "https" { return url }
        #if DEBUG
        if url.scheme == "http", ["localhost", "127.0.0.1"].contains(host) { return url }
        #endif
        return nil
    }
}

private nonisolated struct BoxScorePending: Error {}

nonisolated struct HubStatsRoute: Sendable {
    let sport: LabSport
    let season: Int
    let resource: String
    let regularOnly: Bool
    let single: Bool
    var playerIDs: [Int] = []
    var path: String { "api/hub-stats/v1/\(sport.key)/seasons/\(season)/\(resource)" }

    func sourceConflict(_ response: HTTPURLResponse, data: Data) -> (any Error)? {
        if response.statusCode == 503, resource.hasSuffix("/box"),
           response.value(forHTTPHeaderField: "X-Hub-Box-Refresh") == "pending",
           data.count <= 1024, let notice = try? NBAParse.json(data),
           notice["boxRefreshPending"].bool, notice["sport"].string == sport.key,
           notice["season"].number == Double(season),
           resource == "games/\(notice["gameID"].string)/box" {
            return BoxScorePending()
        }
        if response.statusCode == 503, resource.contains("/career/"),
           response.value(forHTTPHeaderField: "X-Hub-History-Refresh") == "pending" {
            return CareerHistoryPending()
        }
        guard response.statusCode == 409, sport == .nhl, resource.contains("/career/") else { return nil }
        struct Notice: Decodable {
            let code, error, sport, phase, conflictID: String
            let player, season: Int
        }
        guard data.count <= 1024,
              response.value(forHTTPHeaderField: "Cache-Control")?.lowercased() == "no-store",
              response.mimeType == "application/json",
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any], fields.count == 7,
              let notice = try? JSONDecoder().decode(Notice.self, from: data),
              notice.code == "source_conflict", notice.error == "Career history temporarily unavailable",
              notice.sport == "nhl", notice.season == season, notice.player > 0,
              notice.conflictID.utf8.count == 64, notice.conflictID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              resource == "players/\(notice.player)/career/\(notice.phase)" else { return LabStatsError.unavailable }
        return LabStatsError.sourceConflict
    }

    init(_ route: String, now: Date = .now) throws {
        guard route.first == "/", let url = URLComponents(string: "https://route.invalid" + route),
              url.host == "route.invalid", url.fragment == nil, url.user == nil, url.password == nil else { throw LabStatsError.unavailable }
        let parts = url.path.split(separator: "/")
        guard (3...5).contains(parts.count), parts[1] == "v1", let sport = LabSport(rawValue: parts[0].uppercased()) else { throw LabStatsError.unavailable }
        self.sport = sport
        switch sport {
        case .nba: season = BDLParse.season(now)
        case .nfl: season = BDLNFLParse.season(now: now)
        case .mlb: season = BDLMLBParse.season(now: now)
        case .nhl: season = BDLNHLParse.season(now: now)
        }
        let items = url.queryItems ?? []
        guard items.count <= 110, items.allSatisfy({ $0.value != nil }) else { throw LabStatsError.unavailable }
        let q = Dictionary(grouping: items, by: \.name).mapValues { $0.map { $0.value! } }
        guard q.allSatisfy({ key, values in values.count == 1 || (sport == .nfl && key == "season_types[]" && values == ["2", "3"])
            || (key == "player_ids[]" && values.count <= 100) }),
              q["per_page"] == nil || q["per_page"] == ["100"] else { throw LabStatsError.unavailable }
        func ids(_ values: [String]) throws -> [Int] {
            let result = values.compactMap(Int.init)
            guard result.count == values.count, Set(result).count == result.count,
                  zip(values, result).allSatisfy({ $0.1 > 0 && $0.0 == String($0.1) }) else { throw LabStatsError.unavailable }
            return result
        }
        if sport == .nba, parts.count == 4, parts[2] == "season_averages", parts[3] == "general" {
            guard Set(q.keys).isSubset(of: ["season", "season_type", "type", "player_ids[]", "per_page"]),
                  q["season"] == [String(season)], q["season_type"] == ["regular"], q["type"] == ["base"] else { throw LabStatsError.unavailable }
            resource = "player-averages"; regularOnly = false; single = false
            playerIDs = try ids(q["player_ids[]"] ?? [])
        } else if [.mlb, .nfl].contains(sport), parts.count == 3, parts[2] == "season_stats" {
            let phase = sport == .nfl ? "season_types[]" : "season_type", expected = sport == .nfl ? "2" : "regular"
            guard Set(q.keys).isSubset(of: ["season", phase, "team_id", "player_ids[]", "per_page"]),
                  q["season"] == [String(season)], q[phase] == [expected] else { throw LabStatsError.unavailable }
            regularOnly = false; single = false
            playerIDs = try ids(q["player_ids[]"] ?? [])
            if let raw = q["team_id"]?.first {
                guard playerIDs.isEmpty, let team = try ids([raw]).first else { throw LabStatsError.unavailable }
                resource = "teams/\(team)/player-totals/regular"
            } else { resource = "player-totals/regular" }
        } else if sport == .nfl, parts.count == 3, parts[2] == "team_season_stats" {
            guard Set(q.keys).isSubset(of: ["season", "season_types[]", "team_ids[]", "per_page"]),
                  q["season"] == [String(season)], q["season_types[]"] == ["2"],
                  let raw = q["team_ids[]"]?.first, q["team_ids[]"]?.count == 1, let team = try ids([raw]).first else { throw LabStatsError.unavailable }
            resource = "teams/\(team)/summary"; regularOnly = false; single = false
        } else if sport == .mlb, parts.count == 4, parts[2] == "teams", parts[3] == "season_stats" {
            guard Set(q.keys).isSubset(of: ["season", "season_type", "team_id", "per_page"]), q["season"] == [String(season)],
                  q["season_type"] == ["regular"], let raw = q["team_id"]?.first, let team = try ids([raw]).first else { throw LabStatsError.unavailable }
            resource = "teams/\(team)/summary"; regularOnly = false; single = false
        } else if sport == .nhl, parts.count == 5, parts[2] == "teams", parts[4] == "season_stats" {
            guard Set(q.keys).isSubset(of: ["season", "postseason"]), q["season"] == [String(season)],
                  q["postseason"] == ["false"], let team = try ids([String(parts[3])]).first else { throw LabStatsError.unavailable }
            resource = "teams/\(team)/summary"; regularOnly = false; single = false
        } else if sport == .nhl, parts.count == 4, parts[2] == "player_stats", parts[3] == "leaders" {
            guard Set(q.keys).isSubset(of: ["season", "type", "postseason"]), q["season"] == [String(season)],
                  q["postseason"] == ["false"], let metric = q["type"]?.first,
                  Set(NHLPlayerStat.allCases.map(\.apiKey)).contains(metric) else { throw LabStatsError.unavailable }
            resource = "player-statistics/" + metric; regularOnly = false; single = false
        } else if sport == .nfl, parts.count == 4, parts[2] == "fantasy", parts[3] == "weekly_stats" {
            guard Set(q.keys).isSubset(of: ["season", "week", "per_page"]), q["season"] == [String(season)],
                  let raw = q["week"]?.first, let week = Int(raw), raw == String(week), (1...18).contains(week) else { throw LabStatsError.unavailable }
            resource = "fantasy/weeks/\(week)"; regularOnly = false; single = false
        } else if parts[2] == "players" {
            regularOnly = false
            guard Set(q.keys).isSubset(of: ["team_ids[]", "seasons[]", "player_ids[]", "per_page"]),
                  q["seasons[]"] == nil || (sport == .nhl && q["seasons[]"] == [String(season)]) else { throw LabStatsError.unavailable }
            if parts.count == 4, parts[3] != "active" {
                guard sport != .nhl, q.isEmpty, let id = Int(parts[3]), id > 0, parts[3] == String(id) else { throw LabStatsError.unavailable }
                resource = "players/\(id)/bio"; single = true
            } else {
                guard (sport == .nhl && parts.count == 3) || (sport != .nhl && parts.count == 4 && parts[3] == "active") else { throw LabStatsError.unavailable }
                single = false
                if let raw = q["player_ids[]"]?.first {
                    guard sport == .nhl, q["player_ids[]"]?.count == 1, q["team_ids[]"] == nil, q["seasons[]"] == nil,
                          let id = Int(raw), id > 0, raw == String(id) else { throw LabStatsError.unavailable }
                    resource = "players/\(id)/bio"
                } else if let raw = q["team_ids[]"]?.first {
                    guard let id = Int(raw), id > 0, raw == String(id) else { throw LabStatsError.unavailable }
                    resource = "teams/\(id)/roster"
                } else { resource = "players" }
            }
        } else if parts.count == 3, parts[2] == "standings" {
            single = false
            guard Set(q.keys).isSubset(of: ["season", "per_page"]), q["season"] == [String(season)] else { throw LabStatsError.unavailable }
            resource = "standings"; regularOnly = false
        } else if parts.count == 3, parts[2] == "games" {
            single = false
            guard Set(q.keys).isSubset(of: ["team_ids[]", "seasons[]", "dates[]", "postseason", "season_types[]", "per_page"]),
                  q["postseason"] == nil || (sport == .nba && q["postseason"] == ["false"]),
                  q["season_types[]"] == nil || (sport == .nfl && [ ["2"], ["2", "3"] ].contains(q["season_types[]"]!)) else { throw LabStatsError.unavailable }
            regularOnly = q["postseason"] == ["false"] || q["season_types[]"] == ["2"]
            if let date = q["dates[]"]?.first {
                guard q["team_ids[]"] == nil, q["seasons[]"] == nil, q["postseason"] == nil, q["season_types[]"] == nil,
                      date.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil else { throw LabStatsError.unavailable }
                resource = "scoreboard/" + date
            } else {
                guard q["seasons[]"] == [String(season)] else { throw LabStatsError.unavailable }
                if let raw = q["team_ids[]"]?.first {
                    guard let team = Int(raw), team > 0, raw == String(team), q["postseason"] == nil else { throw LabStatsError.unavailable }
                    resource = "teams/\(team)/schedule"
                } else { resource = "games" }
            }
        } else { throw LabStatsError.unavailable }
    }
    init(boxGame: Int, sport: LabSport, now: Date = .now) throws {
        guard boxGame > 0 else { throw LabStatsError.unavailable }
        self.sport = sport
        switch sport {
        case .nba: season = BDLParse.season(now)
        case .nfl: season = BDLNFLParse.season(now: now)
        case .mlb: season = BDLMLBParse.season(now: now)
        case .nhl: season = BDLNHLParse.season(now: now)
        }
        resource = "games/\(boxGame)/box"; regularOnly = false; single = false
    }
    init(careerPlayer: Int, sport: LabSport, phase: BDLCareerPhase, now: Date = .now) throws {
        guard careerPlayer > 0 else { throw LabStatsError.unavailable }
        self.sport = sport
        switch sport {
        case .nba: season = BDLParse.season(now)
        case .nfl: season = BDLNFLParse.season(now: now)
        case .mlb: season = BDLMLBParse.season(now: now)
        case .nhl: season = BDLNHLParse.season(now: now)
        }
        resource = "players/\(careerPlayer)/career/\(phase.rawValue)"; regularOnly = false; single = false
    }
    init(nflDefenseTeam: Int, season: Int, now: Date = .now) throws {
        guard nflDefenseTeam > 0, season == BDLNFLParse.season(now: now) else { throw LabStatsError.unavailable }
        sport = .nfl; self.season = season; resource = "teams/\(nflDefenseTeam)/defense-games/regular"; regularOnly = false; single = false
    }
}

/// Reads prepared product snapshots only. It never knows the provider key.
actor HubStatsTransport {
    static let shared = HubStatsTransport(origin: HubStatsConfiguration.origin ?? URL(string: "https://invalid.invalid")!)
    private let origin: URL
    private let api: APIClient
    private let directory: URL?
    private let now: @Sendable () -> Date
    nonisolated let cacheNamespace: String
    private struct Flight { let id: UUID; let forced: Bool; let task: Task<NBAJSON, Error> }
    private var flights: [String: Flight] = [:]
    private var memory: [String: (NBAJSON, Date)] = [:]
    init(origin: URL, api: APIClient = APIClient(session: BDLRedirectGuard.session()), directory: URL? = nil,
         now: @escaping @Sendable () -> Date = { .now }) {
        self.origin = origin; self.api = api; self.directory = directory; self.now = now
        cacheNamespace = "nba-hub-shared-v1-" + SHA256.hash(data: Data(origin.absoluteString.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() + "-"
    }
    private func file(_ route: HubStatsRoute) -> NBAFileCache {
        let name = SHA256.hash(data: Data((origin.absoluteString + "/" + route.path).utf8)).map { String(format: "%02x", $0) }.joined()
        return NBAFileCache(name: "nba-hub-shared-raw-v1-\(name).json", directory: directory)
    }
    private func receipt(_ json: NBAJSON, route: HubStatsRoute) throws -> BDLReceipt {
        let formatter = ISO8601DateFormatter.labStats
        guard json["schemaVersion"].number == 1, json["complete"].bool,
              json["sport"].string == route.sport.key, json["season"].number == Double(route.season),
              json["resource"].string == route.resource,
              json["generation"].string.range(of: "^\\d+(?::\\d+)*$", options: .regularExpression) != nil,
              case .array = json["data"],
              let fetched = formatter.date(from: json["fetchStartedAt"].string), fetched <= now().addingTimeInterval(5),
              let fresh = formatter.date(from: json["freshUntil"].string),
              let usable = formatter.date(from: json["usableUntil"].string), fetched <= fresh, fresh <= usable,
              now() < usable else { throw LabStatsError.unavailable }
        var rows = json["data"].array
        if !route.playerIDs.isEmpty { let allowed = Set(route.playerIDs); rows = rows.filter { Int($0["player"]["id"].string).map(allowed.contains) == true } }
        if route.resource.hasPrefix("teams/") {
            let components = route.resource.split(separator: "/"), team = String(components[1])
            if components.last == "schedule" {
                let away = route.sport == .nba || route.sport == .nfl ? "visitor_team" : "away_team"
                guard rows.allSatisfy({ $0["season"].number == Double(route.season)
                    && [$0["home_team"]["id"].string, $0[away]["id"].string].contains(team) }) else { throw LabStatsError.unavailable }
            } else if components.last == "roster" {
                guard rows.allSatisfy({ row in
                    route.sport == .nhl ? row["teams"].array.contains { $0["id"].string == team && $0["season"].number == Double(route.season) }
                        : row["team"]["id"].string == team
                }) else { throw LabStatsError.unavailable }
            }
        }
        if route.resource.hasPrefix("players/"), route.resource.hasSuffix("/bio") {
            let expected = route.resource.split(separator: "/")[1]
            guard rows.count == 1, rows[0]["id"].string == String(expected) else { throw LabStatsError.unavailable }
        }
        if route.resource.hasPrefix("players/"), route.resource.contains("/career/") {
            let parts = route.resource.split(separator: "/")
            guard rows.count == 1, rows[0]["player"].string == String(parts[1]),
                  rows[0]["phase"].string == String(parts[3]), rows[0]["latestCheckedSeason"].number == Double(route.season) else { throw LabStatsError.unavailable }
        }
        if route.resource.hasPrefix("games/"), route.resource.hasSuffix("/box") {
            let expected = String(route.resource.split(separator: "/")[1])
            guard rows.count == 1, rows[0]["gameID"].string == expected,
                  rows[0]["game"]["id"].string == expected,
                  rows[0]["game"]["season"].number == Double(route.season) else { throw LabStatsError.unavailable }
        }
        if route.regularOnly { rows = rows.filter { !$0["postseason"].bool } }
        if route.single, rows.count != 1 { throw LabStatsError.unavailable }
        let body: NBAJSON = .object(["data": route.single ? rows[0] : .array(rows), "meta": .object(["next_cursor": .null])])
        let validity = LabStatsValidity(generation: json["generation"].string, season: route.season, sport: route.sport,
                                        fetched: fetched, freshUntil: fresh, usableUntil: usable,
                                        historyRefreshPending: route.resource.contains("/career/") && json["historyRefreshPending"].bool ? true : nil)
        return BDLReceipt(data: try JSONEncoder().encode(body), date: fetched, validity: validity)
    }
    func cached(_ raw: String, maxAge: TimeInterval) async -> BDLReceipt? {
        guard let route = try? HubStatsRoute(raw, now: now()) else { return nil }
        if let saved = memory[route.path], let receipt = try? receipt(saved.0, route: route), now().timeIntervalSince(receipt.date) < maxAge { return receipt }
        guard let data = await file(route).read(), let json = try? JSONDecoder().decode(NBAJSON.self, from: data),
              let result = try? receipt(json, route: route), now().timeIntervalSince(result.date) < maxAge else { return nil }
        return result
    }
    func request(_ raw: String, force: Bool) async throws -> BDLReceipt {
        try await request(HubStatsRoute(raw, now: now()), force: force)
    }
    func box(game: Int, sport: LabSport, force: Bool) async throws -> BDLReceipt {
        let result = try await request(HubStatsRoute(boxGame: game, sport: sport, now: now()), force: force)
        let rows = try result.json["data"].array
        guard rows.count == 1, rows[0]["gameID"].number == Double(game), rows[0]["game"]["id"].number == Double(game) else { throw LabStatsError.unavailable }
        return result
    }
    func career(player: Int, sport: LabSport, phase: BDLCareerPhase, force: Bool) async throws -> BDLReceipt {
        let result = try await request(HubStatsRoute(careerPlayer: player, sport: sport, phase: phase, now: now()), force: force)
        let rows = try result.json["data"].array
        guard rows.count == 1, rows[0]["player"].number == Double(player), rows[0]["phase"].string == phase.rawValue else { throw LabStatsError.unavailable }
        return result
    }
    func teamDefense(team: Int, season: Int, force: Bool) async throws -> BDLReceipt {
        try await request(HubStatsRoute(nflDefenseTeam: team, season: season, now: now()), force: force)
    }
    private func request(_ route: HubStatsRoute, force: Bool) async throws -> BDLReceipt {
        guard origin.host != "invalid.invalid" else { throw LabStatsError.unavailable }
        let path = route.path
        try Task.checkCancellation()
        if let flight = flights[path] {
            if !force || flight.forced {
                let json = try await flight.task.value; try Task.checkCancellation()
                return try receipt(json, route: route)
            }
            flight.task.cancel()
        }
        if !force, let saved = memory[path], now().timeIntervalSince(saved.1) < 10,
           let result = try? receipt(saved.0, route: route) { return result }
        let id = UUID(), url = origin.appending(path: path)
        let task = Task { [api] in
            // A cold archived game can wait for the next scheduled minute. Keep
            // concurrent opens on the same flight and stop on cancellation.
            for delay in [0, 2, 8, 16, 25, 30] {
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                try Task.checkCancellation()
                do {
                    let data = try await api.data(.url(url), cachePolicy: force || delay > 0 ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData,
                                                  responseError: { route.sourceConflict($0, data: $1) })
                    guard data.count <= 8 * 1024 * 1024 else { throw LabStatsError.unavailable }
                    return try NBAParse.json(data)
                } catch is BoxScorePending { continue }
            }
            throw LabStatsError.unavailable
        }
        flights[path] = Flight(id: id, forced: force, task: task)
        do {
            let json = try await task.value
            guard flights[path]?.id == id else { throw CancellationError() }
            let result = try receipt(json, route: route)
            if let data = try? JSONEncoder().encode(json) { await file(route).write(data) }
            guard flights[path]?.id == id else { throw CancellationError() }
            memory[path] = (json, now()); flights[path] = nil
            if memory.count > 128, let oldest = memory.min(by: { $0.value.1 < $1.value.1 })?.key { memory.removeValue(forKey: oldest) }
            try Task.checkCancellation(); return result
        } catch {
            if flights[path]?.id == id { flights[path] = nil }
            if !force, !APIError.isCancellation(error), !(error is LabStatsError), !(error is CareerHistoryPending),
               let data = await file(route).read(), let json = try? JSONDecoder().decode(NBAJSON.self, from: data),
               let saved = try? receipt(json, route: route) { return saved }
            throw error
        }
    }
    func cancelPending(sport: String? = nil) {
        for (path, flight) in flights where sport == nil || path.hasPrefix("api/hub-stats/v1/\(sport!)/") {
            flight.task.cancel(); flights.removeValue(forKey: path)
        }
    }
}
