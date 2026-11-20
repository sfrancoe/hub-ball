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
              (["", "/"].contains(url.path) || url.scheme == "https" && url.path.range(of: #"^/private/[a-f0-9]{48}$"#, options: .regularExpression) != nil) else { return nil }
        if url.scheme == "https" { return url }
        #if DEBUG
        if url.scheme == "http", ["localhost", "127.0.0.1"].contains(host) { return url }
        #endif
        return nil
    }
}

nonisolated struct HubStatsRoute: Sendable {
    let sport: LabSport
    let season: Int
    let resource: String
    let regularOnly: Bool
    let single: Bool
    var playerIDs: [Int] = []
    var screen: String {
        let parts = resource.split(separator: "/")
        if parts.first == "teams" { return "teams/\(parts[1])/" + (parts.last == "roster" ? "players" : "home") }
        if resource == "standings" || parts.first == "scoreboard" || parts.first == "games" && parts.count > 1 || parts.first == "players" && parts.count > 1 { return resource }
        if resource == "games" || parts.first == "fantasy" { return "fantasy" }
        return "stats"
    }
    var path: String { "v1/\(sport.key)/seasons/\(season)/\(screen).json" }

    init(sport: LabSport, season: Int, resource: String) {
        self.sport = sport
        self.season = season
        self.resource = resource
        regularOnly = false
        single = false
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
    private struct Entry { let document: NBAJSON; let checked: Date; let bytes: Int }
    private var memory: [String: Entry] = [:]
    private var flights: [String: Task<NBAJSON, Error>] = [:]
    @TaskLocal nonisolated static var currentScreen: NBAJSON?

    init(origin: URL, api: APIClient = APIClient(session: BDLRedirectGuard.session()), directory: URL? = nil,
         now: @escaping @Sendable () -> Date = { .now }) {
        self.origin = origin; self.api = api; self.directory = directory; self.now = now
        cacheNamespace = "nba-hub-shared-v1-" + SHA256.hash(data: Data(origin.absoluteString.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() + "-"
    }
    private func file(_ path: String) -> URL {
        let name = SHA256.hash(data: Data((origin.absoluteString + "/" + path).utf8)).map { String(format: "%02x", $0) }.joined()
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appending(path: "HubBallScreens").appending(path: name + ".json")
    }

    private func validateRows(_ rows: [NBAJSON], route: HubStatsRoute) throws {
        if route.resource.hasPrefix("teams/") {
            let components = route.resource.split(separator: "/")
            guard components.count >= 3 else { throw LabStatsError.unavailable }
            let team = String(components[1])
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
            guard parts.count == 4, rows.count == 1, rows[0]["player"].string == String(parts[1]),
                  rows[0]["phase"].string == String(parts[3]), rows[0]["latestCheckedSeason"].number == Double(route.season) else { throw LabStatsError.unavailable }
        }
        if route.resource.hasPrefix("games/"), route.resource.hasSuffix("/box") {
            let expected = String(route.resource.split(separator: "/")[1])
            guard rows.count == 1, rows[0]["gameID"].string == expected,
                  rows[0]["game"]["id"].string == expected,
                  rows[0]["game"]["season"].number == Double(route.season) else { throw LabStatsError.unavailable }
        }
    }

    private func remember(_ document: NBAJSON, path: String, checked: Date, bytes: Int) {
        memory[path] = Entry(document: document, checked: checked, bytes: bytes)
        while memory.count > 1 && (memory.count > 16 || memory.values.reduce(0, { $0 + $1.bytes }) > 32 * 1024 * 1024) {
            guard let oldest = memory.filter({ $0.key != path }).min(by: { $0.value.checked < $1.value.checked }) else { break }
            memory.removeValue(forKey: oldest.key)
        }
    }

    private func decode(_ data: Data, path: String) throws -> NBAJSON {
        guard data.count <= 32 * 1024 * 1024 else { throw LabStatsError.unavailable }
        let json = try NBAParse.json(data)
        let sport = json["sport"].string, season = json["season"].string, screen = json["screen"].string
        guard json["schemaVersion"].number == 1, path == "v1/\(sport)/seasons/\(season)/\(screen).json",
              let league = LabSport(rawValue: sport.uppercased()), let year = Int(season),
              let generated = NBAParse.date(json["generatedAt"].string), generated <= now().addingTimeInterval(5),
              case let .object(parts) = json["sections"], !parts.isEmpty else { throw LabStatsError.unavailable }
        for (name, part) in parts {
            guard part["resource"].string == name, part["sport"].string == sport, part["season"].string == season,
                  part["complete"].bool, part["schemaVersion"].number == 1, case .array = part["data"],
                  let fetched = NBAParse.date(part["fetchStartedAt"].string), fetched <= generated,
                  let fresh = NBAParse.date(part["freshUntil"].string), let usable = NBAParse.date(part["usableUntil"].string),
                  fetched <= fresh, fresh <= usable,
                  part["generation"].string.range(of: #"^\d+(?::\d+)*$"#, options: .regularExpression) != nil else { throw LabStatsError.unavailable }
            try validateRows(part["data"].array, route: HubStatsRoute(sport: league, season: year, resource: name))
        }
        return json
    }

    func savedScreen(_ path: String) -> NBAJSON? {
        if let entry = memory[path] { return entry.document }
        guard let data = try? Data(contentsOf: file(path)), let json = try? decode(data, path: path) else { return nil }
        remember(json, path: path, checked: .distantPast, bytes: data.count)
        return json
    }

    private static func obsoleteLeagueSection(_ key: String, sport: String) -> Bool {
        if sport == "mlb" { return key == "players" || key.hasSuffix("/roster") || key.hasPrefix("teams/") && key.hasSuffix("/player-totals/regular") }
        if sport == "nfl" { return key == "players" || key == "player-totals/regular" || key.hasSuffix("/roster") }
        return sport == "nhl" && key.hasSuffix("/roster")
    }

    func refreshScreen(_ path: String, force: Bool = false) async throws -> NBAJSON {
        if let flight = flights[path] { return try await flight.value }
        if !force, let entry = memory[path], now().timeIntervalSince(entry.checked) < 15 { return entry.document }
        let task = Task { () throws -> NBAJSON in
            defer { flights[path] = nil }
            let data = try await api.data(.url(origin.appending(path: path)),
                cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
            let json = try decode(data, path: path)
            try Task.checkCancellation()
            if let prior = savedScreen(path) {
                guard json["generatedAt"].string >= prior["generatedAt"].string else { return prior }
                if case let .object(parts) = prior["sections"] {
                    for (key, previous) in parts {
                        let next = json["sections"][key]
                        if !next.exists && (key.hasPrefix("scoreboard/") || json["screen"].string == "stats" && Self.obsoleteLeagueSection(key, sport: json["sport"].string)) { continue }
                        guard next["fetchStartedAt"].string >= previous["fetchStartedAt"].string else { return prior }
                    }
                }
            }
            let url = file(path)
            remember(json, path: path, checked: now(), bytes: data.count)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
            trimDisk(at: url.deletingLastPathComponent(), keeping: url)
            return json
        }
        flights[path] = task
        return try await task.value
    }

    private func trimDisk(at directory: URL, keeping current: URL) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        let entries = files.compactMap { url -> (URL, Int, Date)? in
            guard let info = try? url.resourceValues(forKeys: keys), let bytes = info.fileSize else { return nil }
            return (url, bytes, info.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var total = entries.reduce(0) { $0 + $1.1 }
        for (url, bytes, _) in entries where total > 192 * 1024 * 1024 && url != current {
            if (try? FileManager.default.removeItem(at: url)) != nil { total -= bytes }
        }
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
              let usable = formatter.date(from: json["usableUntil"].string), fetched <= fresh, fresh <= usable else { throw LabStatsError.unavailable }
        var rows = json["data"].array
        if !route.playerIDs.isEmpty { let allowed = Set(route.playerIDs); rows = rows.filter { Int($0["player"]["id"].string).map(allowed.contains) == true } }
        if route.regularOnly { rows = rows.filter { !$0["postseason"].bool } }
        if route.single, rows.count != 1 { throw LabStatsError.unavailable }
        let body: NBAJSON = .object(["data": route.single ? rows[0] : .array(rows), "meta": .object(["next_cursor": .null])])
        let validity = LabStatsValidity(generation: json["generation"].string, season: route.season, sport: route.sport,
                                        fetched: fetched, freshUntil: fresh, usableUntil: usable,
                                        historyRefreshPending: route.resource.contains("/career/") && json["historyRefreshPending"].bool ? true : nil)
        return BDLReceipt(data: try JSONEncoder().encode(body), date: fetched, validity: validity, parsed: body)
    }
    func cached(_ raw: String, maxAge: TimeInterval) async -> BDLReceipt? {
        guard let route = try? HubStatsRoute(raw, now: now()) else { return nil }
        guard let document = Self.currentScreen ?? savedScreen(route.path) else { return nil }
        return try? receipt(document["sections"][route.resource], route: route)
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
        try Task.checkCancellation()
        if let document = Self.currentScreen { return try receipt(document["sections"][route.resource], route: route) }
        let saved = savedScreen(route.path).flatMap { try? receipt($0["sections"][route.resource], route: route) }
        if !force, let saved {
            Task { _ = try? await refreshScreen(route.path) }
            return saved
        }
        do {
            let document = try await refreshScreen(route.path, force: force)
            return try receipt(document["sections"][route.resource], route: route)
        } catch {
            if APIError.isCancellation(error) { throw error }
            if let saved { return saved }
            throw error
        }
    }
    func cancelPending(sport: String? = nil) {
        for (path, task) in flights where sport == nil || path.hasPrefix("v1/\(sport!)/") { task.cancel() }
    }
}
