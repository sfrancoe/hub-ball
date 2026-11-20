import Foundation
import CryptoKit
import Security

/// Private, single-device Lab credential. Never included in the application bundle.
nonisolated enum BDLCredential {
    private static let service = "com.sfrancoe.HubBall.NBALab.balldontlie"
    static func read() -> String? {
        guard Bundle.main.bundleIdentifier == "com.sfrancoe.HubBall.NBALab", !HubStatsConfiguration.enabled else { return nil }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "nba",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ value: String) throws {
        guard Bundle.main.bundleIdentifier == "com.sfrancoe.HubBall.NBALab", !HubStatsConfiguration.enabled else { throw BDLError.missingKey }
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value < 127 }) else { throw BDLError.missingKey }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "nba"]
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(attributes, uniquingKeysWith: { _, new in new }) as CFDictionary, nil) == errSecSuccess else { throw BDLError.missingKey }
        } else if status != errSecSuccess { throw BDLError.missingKey }
    }
    static func bootstrap() {
        #if HUB_NBA_PROTOTYPE && DEBUG
        guard !HubStatsConfiguration.enabled, ProcessInfo.processInfo.environment["HUB_UNIT_TESTS"] != "1",
              let value = ProcessInfo.processInfo.environment["HUB_BDL_BOOTSTRAP_KEY"] else { return }
        try? save(value)
        #endif
    }
}

nonisolated enum BDLError: Error, LocalizedError {
    case missingKey, rateLimit, unauthorized, invalidResponse
    var errorDescription: String? {
        switch self {
        case .missingKey: "Add your BALLDONTLIE key in MLB, NBA, NFL or NHL Settings."
        case .rateLimit: "BALLDONTLIE’s request limit was reached. Please wait a minute and retry."
        case .unauthorized: "BALLDONTLIE access expired or the key was rejected. Check your API key and sport subscription in Settings."
        case .invalidResponse: "BALLDONTLIE returned incomplete data. Please retry."
        }
    }
}

nonisolated struct BDLReceipt: Codable, Sendable {
    let data: Data
    let date: Date
    var validity: LabStatsValidity? = nil
    var parsed: NBAJSON? = nil
    private enum CodingKeys: String, CodingKey { case data, date, validity }
    var json: NBAJSON { get throws { if let parsed { return parsed }; return try NBAParse.json(data) } }
}

/// One account gate for all four sports, with route-isolated caches. No ESPN fallback and no bundled key.
actor BDLClient {
    static let shared = BDLClient(lab: LabStatsConfiguration.enabled ? .shared : nil,
                                  shared: HubStatsConfiguration.enabled ? .shared : nil)
    private let api: APIClient
    private let credential: @Sendable () -> String?
    private let gate: BDLRequestGate
    private let directory: URL?
    private let lab: LabStatsTransport?
    private let shared: HubStatsTransport?
    nonisolated let usesSharedStats: Bool
    nonisolated let sharedCacheNamespace: String?
    nonisolated func cacheName(_ name: String) -> String { (sharedCacheNamespace ?? "") + name }
    private var entries: [String: BDLReceipt] = [:]
    private var flights: [String: Task<BDLReceipt, Error>] = [:]
    private var seeded = false
    init(api: APIClient = APIClient(session: BDLRedirectGuard.session()), spacing: TimeInterval = BDLRequestGate.defaultSpacing,
         directory: URL? = nil, credential: @escaping @Sendable () -> String? = { BDLCredential.read() }, lab: LabStatsTransport? = nil, shared: HubStatsTransport? = nil) {
        self.api = api; self.directory = directory; self.credential = credential
        self.lab = lab
        self.shared = shared
        sharedCacheNamespace = shared?.cacheNamespace
        usesSharedStats = lab != nil
        gate = BDLRequestGate(spacing: spacing, directory: directory)
    }
    private func file(_ route: String) -> NBAFileCache {
        let hash = SHA256.hash(data: Data(route.utf8)).map { String(format: "%02x", $0) }.joined()
        return NBAFileCache(name: "nba-bdl-raw-\(hash).json", directory: directory)
    }
    private func seed() {
        guard !seeded else { return }; seeded = true
        guard directory == nil,
              let url = Bundle.main.url(forResource: "bdl-trial-cache", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([String: BDLReceipt].self, from: data) else { return }
        entries = saved
    }
    func cancelPending(sport: String? = nil) async {
        if let shared { await shared.cancelPending(sport: sport) }
        for (route, task) in flights where sport == nil || route.hasPrefix("/\(sport!)/") { task.cancel() }
        // Keep reservations: cancellation never grants extra calls in the rolling minute.
    }
    func cancelOtherSchedules(except route: String) {
        let prefix = route.hasPrefix("/nhl/") ? "/nhl/v1/games?team_ids[]=" : route.hasPrefix("/mlb/") ? "/mlb/v1/games?team_ids[]=" : route.hasPrefix("/nfl/") ? "/nfl/v1/games?team_ids[]=" : "/nba/v1/games?team_ids[]="
        for (key, task) in flights where key.hasPrefix(prefix) && key != route && !key.hasPrefix(route + "&cursor=") {
            task.cancel()
        }
    }
    /// Read a complete saved response without touching the request queue or network.
    func cached(_ route: String, maxAge: TimeInterval) async -> BDLReceipt? {
        if let shared { return await shared.cached(route, maxAge: maxAge) }
        if lab != nil, route.hasPrefix("/nba/") { return nil }
        seed()
        if let disk = await file(route).read(), let saved = try? JSONDecoder().decode(BDLReceipt.self, from: disk),
           saved.date > (entries[route]?.date ?? .distantPast) { entries[route] = saved }
        guard let entry = entries[route], (0..<maxAge).contains(Date().timeIntervalSince(entry.date)) else { return nil }
        return entry
    }
    func cachedPages(_ route: String, maxAge: TimeInterval) async throws -> (rows: [NBAJSON], date: Date, validity: LabStatsValidity?)? {
        var rows: [NBAJSON] = [], cursor = "", seen = Set<String>(), oldest = Date.distantFuture
        var validity: LabStatsValidity?
        repeat {
            guard let page = await cached(route + (cursor.isEmpty ? "" : "&cursor=\(cursor)"), maxAge: maxAge) else { return nil }
            let json = try page.json
            guard case .array = json["data"] else { throw BDLError.invalidResponse }
            rows += json["data"].array; oldest = min(oldest, page.date)
            if let value = page.validity { validity = validity.map { $0.intersecting(value) } ?? value }
            cursor = json["meta"]["next_cursor"].string
            if !cursor.isEmpty, !seen.insert(cursor).inserted { throw BDLError.invalidResponse }
            guard seen.count < 100 else { throw BDLError.invalidResponse }
        } while !cursor.isEmpty
        return (rows, oldest, validity)
    }
    func request(_ route: String, ttl: TimeInterval, force: Bool, cancelWithCaller: Bool = false) async throws -> BDLReceipt {
        try Task.checkCancellation()
        if let shared { return try await shared.request(route, force: force) }
        if let lab, route.hasPrefix("/nba/") { return try await lab.request(route, force: force) }
        guard (route.hasPrefix("/nba/v1/") || route.hasPrefix("/nfl/v1/") || route.hasPrefix("/nhl/v1/") || route.hasPrefix("/mlb/v1/")), !route.contains(".."), !route.contains("#") else { throw BDLError.invalidResponse }
        guard let key = credential(), !key.isEmpty else { throw BDLError.missingKey }
        if let task = flights[route] { return try await task.value }
        let saved = await cached(route, maxAge: ttl)
        // Disk read suspends the actor: another caller may have started this request.
        if let task = flights[route] { return try await task.value }
        if !force, let saved { return saved }
        let task = Task { try await self.fetch(route, key: key) }
        flights[route] = task
        let result: BDLReceipt
        do {
            result = try await withTaskCancellationHandler { try await task.value } onCancel: {
                if cancelWithCaller { task.cancel() }
            }
        } catch { flights[route] = nil; throw error }
        flights[route] = nil
        entries[route] = result
        if entries.count > 128, let oldest = entries.min(by: { $0.value.date < $1.value.date })?.key { entries.removeValue(forKey: oldest) }
        if let data = try? JSONEncoder().encode(result) { await file(route).write(data) }
        try Task.checkCancellation()
        return result
    }
    private func fetch(_ route: String, key: String) async throws -> BDLReceipt {
        try await gate.enter(priority: BDLRequestGate.priority(route))
        await gate.started()
        try Task.checkCancellation()
        guard let url = URL(string: "https://api.balldontlie.io" + route) else { throw BDLError.invalidResponse }
        do {
            let data = try await api.data(.url(url), cachePolicy: .reloadIgnoringLocalCacheData,
                                          headers: ["Authorization": key, "Accept": "application/json"])
            let parsed = try NBAParse.json(data)
            guard parsed["data"].exists else { throw BDLError.invalidResponse }
            return BDLReceipt(data: data, date: .now)
        } catch APIError.http(let status) {
            if status == 429 { await gate.backOff(seconds: 65); throw BDLError.rateLimit }
            if status == 401 || status == 403 { throw BDLError.unauthorized }
            throw APIError.http(status: status)
        }
    }
    func pages(_ route: String, ttl: TimeInterval, force: Bool, cancelWithCaller: Bool = false) async throws -> (rows: [NBAJSON], date: Date, validity: LabStatsValidity?) {
        var rows: [NBAJSON] = [], cursor = "", seen = Set<String>(), oldest = Date.distantFuture
        var validity: LabStatsValidity?
        repeat {
            try Task.checkCancellation()
            let page = try await request(route + (cursor.isEmpty ? "" : "&cursor=\(cursor)"), ttl: ttl, force: force, cancelWithCaller: cancelWithCaller)
            let json = try page.json
            guard case .array = json["data"] else { throw BDLError.invalidResponse }
            rows += json["data"].array; oldest = min(oldest, page.date)
            if let next = page.validity { validity = validity.map { $0.intersecting(next) } ?? next }
            cursor = json["meta"]["next_cursor"].string
            if !cursor.isEmpty, !seen.insert(cursor).inserted { throw BDLError.invalidResponse }
            guard seen.count < 100 else { throw BDLError.invalidResponse }
        } while !cursor.isEmpty
        return (rows, oldest, validity)
    }
    func sharedBox(game: Int, sport: LabSport, force: Bool) async throws -> BDLReceipt {
        guard let shared else { throw LabStatsError.unavailable }
        return try await shared.box(game: game, sport: sport, force: force)
    }
    func sharedCareer(player: Int, sport: LabSport, phase: BDLCareerPhase, force: Bool) async throws -> BDLReceipt {
        guard let shared else { throw LabStatsError.unavailable }
        return try await shared.career(player: player, sport: sport, phase: phase, force: force)
    }
    func sharedTeamDefense(team: Int, season: Int, force: Bool) async throws -> (rows: [NBAJSON], date: Date, validity: LabStatsValidity?) {
        guard let shared else { throw LabStatsError.unavailable }
        let receipt = try await shared.teamDefense(team: team, season: season, force: force)
        return (try receipt.json["data"].array, receipt.date, receipt.validity)
    }
}

/// Refuse redirects rather than forwarding a private Authorization header elsewhere.
nonisolated final class BDLRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration, delegate: BDLRedirectGuard(), delegateQueue: nil)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
