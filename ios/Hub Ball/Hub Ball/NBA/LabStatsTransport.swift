import Foundation
import CryptoKit

extension NBAJSON: Encodable {
    nonisolated func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

nonisolated enum LabStatsConfiguration {
    static var enabled: Bool {
        #if HUB_NBA_PROTOTYPE
        #if DEBUG
        if ProcessInfo.processInfo.environment["HUB_UNIT_TESTS"] == "1" { return false }
        #endif
        // A pilot can never become the keyed regular Lab when configuration is missing.
        // Likewise, launch overrides cannot turn the regular Lab into a pilot.
        return Bundle.main.bundleIdentifier == "com.sfrancoe.HubBall.StatsPilot"
        #else
        return false
        #endif
    }
    static var rawOrigin: String {
        #if HUB_NBA_PROTOTYPE
        guard enabled else { return "" }
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["HUB_LAB_STATS_ORIGIN"] { return value }
        if ProcessInfo.processInfo.environment["HUB_UNIT_TESTS"] == "1" { return "" }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "HUB_LAB_STATS_ORIGIN") as? String ?? ""
        #else
        return ""
        #endif
    }
    static var pilotTeamID: Int? {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["HUB_LAB_STATS_TEAM_ID"] { return Int(value) }
        #endif
        return (Bundle.main.object(forInfoDictionaryKey: "HUB_LAB_STATS_TEAM_ID") as? String).flatMap(Int.init)
    }
    static var pilotTeamIDs: [Int] {
        #if DEBUG
        let configured = ProcessInfo.processInfo.environment["HUB_LAB_STATS_TEAM_IDS"]
            ?? (Bundle.main.object(forInfoDictionaryKey: "HUB_LAB_STATS_TEAM_IDS") as? String)
        #else
        let configured = Bundle.main.object(forInfoDictionaryKey: "HUB_LAB_STATS_TEAM_IDS") as? String
        #endif
        guard let defaultID = pilotTeamID else { return [] }
        guard let configured else { return [2, 23].contains(defaultID) ? [defaultID] : [] }
        return validatedTeamIDs(configured, defaultID: defaultID)
    }
    static func validatedTeamIDs(_ raw: String, defaultID: Int) -> [Int] {
        let values = raw.components(separatedBy: ",")
        let ids = values.compactMap(Int.init)
        guard (1...2).contains(ids.count), ids.count == values.count,
              Set(ids).count == ids.count, ids.contains(defaultID),
              zip(values, ids).allSatisfy({ $0.0 == String($0.1) && [2, 23].contains($0.1) }) else { return [] }
        return ids
    }
    static var pilotTeams: [NBATeam] {
        pilotTeamIDs.compactMap { id in BDLParse.teamIDs[id].flatMap { appID in NBATeam.all.first { $0.id == appID } } }
    }
    static var pilotTeam: NBATeam? {
        guard let id = pilotTeamID, pilotTeamIDs.contains(id), let appID = BDLParse.teamIDs[id] else { return nil }
        return NBATeam.all.first { $0.id == appID }
    }
    static var origin: URL? {
        guard let u = URL(string: rawOrigin), u.user == nil, u.password == nil,
              u.query == nil, u.fragment == nil, ["", "/"].contains(u.path) else { return nil }
        if u.scheme == "https" { return u }
        #if DEBUG
        if u.scheme == "http", ["localhost", "127.0.0.1"].contains(u.host ?? "") { return u }
        #endif
        return nil
    }
}

nonisolated enum LabStatsError: Error, LocalizedError {
    case pending, unavailable, sourceConflict, biographyUnavailable
    var isSourceConflict: Bool {
        if case .sourceConflict = self { return true }
        return false
    }
    var errorDescription: String? {
        switch self {
        case .pending: "This profile is being prepared. Try again in a moment."
        case .unavailable: "Statistics are unavailable. Please retry."
        case .biographyUnavailable: "Stats temporarily unavailable."
        case .sourceConflict: "Career history is temporarily unavailable while conflicting statistics are checked."
        }
    }
}

/// Finite product routes only. This transport never reads or forwards a provider key.
actor LabStatsTransport {
    static let shared = LabStatsTransport(origin: LabStatsConfiguration.origin ?? URL(string: "https://invalid.invalid")!, teamID: LabStatsConfiguration.pilotTeamID ?? 0, scopedProfiles: LabStatsConfiguration.pilotTeamIDs.count > 1)
    nonisolated let cacheNamespace: String
    nonisolated let teamID: Int
    private let origin: URL
    private let scopedProfiles: Bool
    private let api: APIClient
    private let directory: URL?
    private let now: @Sendable () -> Date
    private var files: [String: NBAFileCache] = [:]
    private struct Flight { let id: UUID; let forced: Bool; let task: Task<NBAJSON, Error> }
    private var cached: [String: (NBAJSON, Date)] = [:]
    private var flights: [String: Flight] = [:]
    init(origin: URL, teamID: Int = 2, scopedProfiles: Bool = false, api: APIClient = APIClient(session: BDLRedirectGuard.session()), directory: URL? = nil, now: @escaping @Sendable () -> Date = { .now }) {
        self.origin = origin; self.teamID = teamID; self.api = api; self.directory = directory; self.now = now
        self.scopedProfiles = scopedProfiles
        cacheNamespace = "lab-shared-v3-t\(teamID)-" + SHA256.hash(data: Data(origin.absoluteString.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() + "-"
    }
    private func file(_ path: String) -> NBAFileCache {
        if let saved = files[path] { return saved }
        let digest = SHA256.hash(data: Data((origin.absoluteString + "/team/\(teamID)/" + path).utf8)).map { String(format: "%02x", $0) }.joined()
        let result = NBAFileCache(name: "nba-lab-shared-v1-\(digest).json", directory: directory)
        files[path] = result
        return result
    }
    private var profilePrefix: String { scopedProfiles ? "teams/\(teamID)/" : "" }
    private func read(_ path: String, force: Bool) async throws -> NBAJSON {
        try Task.checkCancellation()
        if let flight = flights[path] {
            if !force || flight.forced { let value = try await flight.task.value; try Task.checkCancellation(); return value }
            flight.task.cancel()
        }
        if !force, let saved = cached[path], now().timeIntervalSince(saved.1) < 10 { return saved.0 }
        let url = origin.appending(path: "api/lab-stats/v1/nba/" + path)
        let id = UUID()
        let task = Task { [api] in
            let data = try await api.data(.url(url), cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
            guard data.count <= 2 * 1024 * 1024 else { throw LabStatsError.unavailable }
            let json = try NBAParse.json(data)
            if json["pending"].bool { throw LabStatsError.pending }
            guard json["schemaVersion"].number == 1 else { throw LabStatsError.unavailable }
            return json
        }
        flights[path] = Flight(id: id, forced: force, task: task)
        do {
            let value = try await task.value
            guard flights[path]?.id == id else { throw CancellationError() }
            if let data = try? JSONEncoder().encode(value) { await file(path).write(data) }
            guard flights[path]?.id == id else { throw CancellationError() }
            cached[path] = (value, now()); flights[path] = nil
            if cached.count > 128, let oldest = cached.min(by: { $0.value.1 < $1.value.1 })?.key { cached.removeValue(forKey: oldest); files.removeValue(forKey: oldest) }
            try Task.checkCancellation()
            return value
        } catch {
            if flights[path]?.id == id { flights[path] = nil }
            if !force, !APIError.isCancellation(error), !(error is LabStatsError),
               let data = await file(path).read(), let value = try? JSONDecoder().decode(NBAJSON.self, from: data) { return value }
            throw error
        }
    }
    private func checked(_ section: NBAJSON) throws -> (NBAJSON, LabStatsValidity) {
        let formatter = ISO8601DateFormatter.labStats
        guard section["schemaVersion"].number == 1, section["complete"].bool,
              section["sport"].string == "nba", section["team"].string == String(teamID),
              section["season"].number == Double(BDLParse.season(now())),
              let fetched = formatter.date(from: section["fetchStartedAt"].string),
              let fresh = formatter.date(from: section["freshUntil"].string),
              let usable = formatter.date(from: section["usableUntil"].string) else { throw LabStatsError.unavailable }
        let validity = LabStatsValidity(generation: section["generation"].string, season: BDLParse.season(now()), teamID: teamID,
                                        fetched: fetched, freshUntil: fresh, usableUntil: usable)
        guard validity.isUsable(at: now()) else { throw LabStatsError.unavailable }
        return (section["data"], validity)
    }
    func refreshHome() async throws {
        _ = try await read("teams/\(teamID)/home/\(BDLParse.season())", force: true)
    }
    func request(_ route: String, force: Bool) async throws -> BDLReceipt {
        guard let c = URLComponents(string: "https://route.invalid" + route) else { throw LabStatsError.unavailable }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        if let requested = q["team_ids[]"], requested != String(teamID) { throw LabStatsError.unavailable }
        var rows: NBAJSON; var validity: LabStatsValidity
        if let id = Int(c.path.split(separator: "/").last ?? ""), c.path == "/nba/v1/players/\(id)" {
            let response = try await read("\(profilePrefix)players/\(id)/bio", force: force)
            (rows, validity) = try checked(response)
            guard rows["id"].number == Double(id), rows["team"]["id"].number == Double(teamID) else { throw LabStatsError.unavailable }
        } else {
            let home = try await read("teams/\(teamID)/home/\(BDLParse.season())", force: force)
            guard home["team"].string == String(teamID) else { throw LabStatsError.unavailable }
            let sections = home["sections"]
            switch c.path {
            case "/nba/v1/games" where q["team_ids[]"] == String(teamID):
                (rows,validity) = try checked(sections["schedule"])
                if sections["schedule"]["overlayFetchStartedAt"].exists {
                    // These rows include current scores. Their shorter deadline also governs the merged cache.
                    let (_, overlay) = try checked(sections["scoreboard"])
                    validity = validity.intersecting(overlay)
                }
            case "/nba/v1/games" where q["dates[]"] != nil:
                (rows,validity) = try checked(sections["scoreboard"])
            case "/nba/v1/standings": (rows,validity) = try checked(sections["standings"])
            case "/nba/v1/season_averages/general":
                let (data,d) = try checked(sections["leaders"]); rows = data["averages"]; validity = d
            case "/nba/v1/players/active":
                let (data,d) = try checked(sections["leaders"]); rows = data["players"]; validity = d
                guard rows.array.allSatisfy({ $0["team"]["id"].number == Double(teamID) }) else { throw LabStatsError.unavailable }
            default: throw LabStatsError.unavailable
            }
        }
        let body = NBAJSON.object(["data":rows, "meta":.object(["next_cursor":.null])])
        return BDLReceipt(data: try JSONEncoder().encode(body), date: validity.fetched, validity: validity)
    }
    func career(_ id: Int, phase: BDLCareerPhase, force: Bool) async throws -> BDLCareerSnapshot {
        let response = try await read("\(profilePrefix)players/\(id)/career/\(phase.rawValue)", force: force)
        guard response["player"].number == Double(id), response["phase"].string == phase.rawValue else { throw LabStatsError.unavailable }
        let (data,validity) = try checked(response)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            guard let date = ISO8601DateFormatter.labStats.date(from: value) else { throw LabStatsError.unavailable }; return date
        }
        var snapshot = try decoder.decode(BDLCareerSnapshot.self, from: JSONEncoder().encode(data))
        snapshot.validity = validity
        return snapshot
    }
}

extension ISO8601DateFormatter {
    nonisolated static var labStats: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return formatter
    }
}
