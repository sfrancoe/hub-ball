import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct HubStatsTransportTests {
    private let instant = Date(timeIntervalSince1970: 1_794_916_800) // November 17, 2026 UTC.
    private func transport(origin: String = "https://hub.fixture.invalid", directory: URL? = nil, clock: HubTransportClock? = nil) -> HubStatsTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HubTransportStub.self]
        let date = instant
        return HubStatsTransport(origin: URL(string: origin)!, api: APIClient(session: URLSession(configuration: configuration)),
                                 directory: directory ?? FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
                                 now: { clock?.date ?? date })
    }
    @Test func missingHockeyBiographyKeepsTheSavedPlayerOrShowsTheProfileMessage() async throws {
        let clock = HubTransportClock(instant)
        HubTransportStub.state.reset(at: instant)
        let players = NHLPlayers(client: BDLClient(credential: { nil }, shared: transport(clock: clock)))
        let verified = try await players.player(549)
        #expect(verified.name == "Verified Goalie")
        clock.date = instant.addingTimeInterval(15)
        HubTransportStub.state.offline = true
        #expect(try await players.player(549).name == verified.name)
        do {
            _ = try await players.player(2376306)
            Issue.record("An unavailable biography returned a player")
        } catch let error as LabStatsError {
            #expect(error.errorDescription == "Stats temporarily unavailable.")
        }
        HubTransportStub.state.offline = false
        #expect(try await players.player(549, force: true).id == verified.id)
    }
    @Test func archivedGameWaitsForItsSharedBoxWithoutASecondTap() async throws {
        HubTransportStub.state.reset(at: instant)
        HubTransportStub.state.queueOneBox()
        let result = try await transport().box(game: 9, sport: .mlb, force: false)
        #expect(try result.json["data"].array.first?["gameID"].number == 9)
        let requests = HubTransportStub.state.requests
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.url?.path.hasSuffix("mlb/seasons/2026/games/9/box") == true && $0.value(forHTTPHeaderField: "Authorization") == nil })
    }
    @Test func nflTotalsRemainAvailableWhileDefenseLogsWarm() async throws {
        HubTransportStub.state.reset(at: instant)
        let client = BDLClient(credential: { nil }, shared: transport())
        let provider = BDLNFLProvider(client: client, season: 2026)
        for team: String? in [LabSport.nfl.defaultTeam.id, nil] {
            let feed = try await provider.leaders(team: team, force: true)
            let passing = try #require(feed.categories.first { $0.id == "passingYards" })
            #expect(passing.leaders.count == (team == nil ? 32 : 1))
            #expect(passing.leaders.first?.value == 210)
            #expect(!feed.categories.contains { $0.id == "passesDefended" })
            let key = team.map { "leaders-" + $0 } ?? "leaders"
            #expect(await provider.validityAt(key)?.sport == .nfl)
        }
    }

    @Test @MainActor func reopenedHawksStandingsFinishTheirAutomaticCheck() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        HubTransportStub.state.reset(at: now)
        let team = try #require(LabSport.nba.team("1"))
        func openHome() -> NBASession {
            let service = transport(origin: "https://hawks.fixture.invalid", directory: directory, clock: HubTransportClock(now))
            let client = BDLClient(directory: directory, credential: { nil }, shared: service)
            return NBASession(team: team, provider: BDLProvider(client: client), standingsCacheDirectory: directory)
        }
        let first = openHome()
        #expect(await first.load("standings"))
        let reopened = openHome()
        await reopened.standings.restore()
        #expect(reopened.standing != nil && reopened.standings.savedSnapshot)
        let previous = HubTransportStub.state.requests.count
        #expect(await reopened.load("standings"))
        #expect(HubTransportStub.state.requests.count > previous)
        #expect(reopened.standing != nil && reopened.standings.validityMessage == nil)
        #expect(reopened.standings.isFresh)
    }

    @Test func mapsFiniteRoutesForAllFourSportsAndRejectsProviderProxyShapes() throws {
        for sport in LabSport.allCases {
            let route = try HubStatsRoute("/\(sport.key)/v1/games?team_ids[]=2&seasons[]=2026&per_page=100", now: instant)
            #expect(route.path == "api/hub-stats/v1/\(sport.key)/seasons/2026/teams/2/schedule")
            #expect(try HubStatsRoute("/\(sport.key)/v1/standings?season=2026", now: instant).resource == "standings")
        }
        for invalid in [
            "https://api.balldontlie.io/nba/v1/games", "/nba/v1/games?url=https://forbidden.invalid",
            "/nba/v1/games?team_ids[]=2&team_ids[]=3&seasons[]=2026", "/nba/v1/games?seasons[]=1900",
            "/nba/v1/standings?season=2026&cursor=3", "/nfl/v1/games?seasons[]=2026&season_types[]=1",
            "/nba/v1/players/7?team_ids[]=2", "/nba/v1/games?team_ids[]=02&seasons[]=2026"
        ] { #expect(throws: LabStatsError.self) { try HubStatsRoute(invalid, now: instant) } }
        for raw in ["https://name:secret@example.com", "https://example.com/api", "https://example.com?key=hidden", "file:///tmp/data"] {
            #expect(HubStatsConfiguration.validatedOrigin(raw) == nil)
        }
    }
    @Test func allSportsUsePreparedSnapshotsWithoutCredentialLookupOrAuthorization() async throws {
        HubTransportStub.state.reset(at: instant)
        let client = BDLClient(credential: { Issue.record("Shared delivery read a provider credential"); return nil }, shared: transport())
        for sport in LabSport.allCases {
            let result = try await client.pages("/\(sport.key)/v1/standings?season=2026", ttl: 300, force: false)
            #expect(result.rows.count == 1)
            #expect(result.rows[0]["sport"].string == sport.key)
            #expect(result.date == instant.addingTimeInterval(-120))
        }
        let requests = HubTransportStub.state.requests
        #expect(requests.count == 4)
        #expect(requests.allSatisfy { $0.url?.host == "hub.fixture.invalid" && $0.url?.path.hasPrefix("/api/hub-stats/v1/") == true
            && $0.value(forHTTPHeaderField: "Authorization") == nil && $0.url?.query == nil })
        await #expect(throws: LabStatsError.self) { try await client.request("/nfl/v1/season_stats?season=2026&unsafe=x", ttl: 1, force: false) }
        #expect(HubTransportStub.state.requests.count == 4)
    }
    @Test func forceRefreshBypassesLocalCacheAndRevalidatesIdentity() async throws {
        HubTransportStub.state.reset(at: instant)
        let service = transport(), route = "/nba/v1/standings?season=2026"
        _ = try await service.request(route, force: false)
        _ = try await service.request(route, force: false)
        #expect(HubTransportStub.state.requests.count == 1)
        HubTransportStub.state.wrongSport = true
        await #expect(throws: LabStatsError.self) { try await service.request(route, force: true) }
        #expect(HubTransportStub.state.requests.count == 2)
    }
    @Test func typedCareersAndBoxesRejectCrossedIdentitiesBeforeCachingAndExpireHonestly() async throws {
        HubTransportStub.state.reset(at: instant)
        let clock = HubTransportClock(instant), service = transport(clock: clock)
        for sport in LabSport.allCases {
            _ = try await service.career(player: 7, sport: sport, phase: .regular, force: true)
            _ = try await service.box(game: 9, sport: sport, force: true)
            HubTransportStub.state.wrongIdentity = true
            await #expect(throws: LabStatsError.self) { try await service.career(player: 7, sport: sport, phase: .playoffs, force: true) }
            await #expect(throws: LabStatsError.self) { try await service.box(game: 9, sport: sport, force: true) }
            HubTransportStub.state.wrongIdentity = false
            _ = try await service.box(game: 9, sport: sport, force: false)
        }
        clock.date = instant.addingTimeInterval(601)
        await #expect(throws: LabStatsError.self) { try await service.career(player: 7, sport: .nfl, phase: .regular, force: false) }
        await #expect(throws: LabStatsError.self) { try await service.box(game: 9, sport: .nhl, force: false) }
        #expect(HubTransportStub.state.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }
    @Test func sharedCachesAndDeadlinesAreSpecificToOriginAndSport() {
        let privateClient = BDLClient(credential: { nil })
        let first = BDLClient(credential: { nil }, shared: transport())
        let other = BDLClient(credential: { nil }, shared: transport(origin: "https://other.fixture.invalid"))
        #expect(privateClient.cacheName("career.json") == "career.json")
        #expect(first.cacheName("career.json") != privateClient.cacheName("career.json"))
        #expect(first.cacheName("career.json") != other.cacheName("career.json"))
        #expect(BDLProvider(client: first).snapshotCacheNamespace != BDLNFLProvider(client: first).snapshotCacheNamespace)
        #expect(BDLMLBProvider(client: first).snapshotCacheNamespace != BDLNHLProvider(client: first).snapshotCacheNamespace)
        let march = Date(timeIntervalSince1970: 1_805_112_000) // March 2027.
        for sport in LabSport.allCases {
            let season: Int
            switch sport {
            case .nba: season = BDLParse.season(march)
            case .nfl: season = BDLNFLParse.season(now: march)
            case .mlb: season = BDLMLBParse.season(now: march)
            case .nhl: season = BDLNHLParse.season(now: march)
            }
            let metadata = LabStatsValidity(generation: "1", season: season, sport: sport, fetched: march.addingTimeInterval(-20),
                                            freshUntil: march.addingTimeInterval(20), usableUntil: march.addingTimeInterval(40))
            #expect(metadata.isFresh(at: march))
            var wrongSport = metadata; wrongSport.sport = sport == .nba ? .mlb : .nba
            #expect(!metadata.intersecting(wrongSport).isUsable(at: march))
        }
    }
    @Test func sharedFilesRemainInsideTheExistingBoundedCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = BDLClient(credential: { nil }, shared: transport())
        for index in 0..<140 {
            await NBAFileCache(name: client.cacheName("raw-\(index).json"), directory: directory).write(Data("{}".utf8))
        }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count <= 128)
    }
    @Test func diskFallbackPreservesDeadlineAndCannotCrossOriginsOrSports() async throws {
        HubTransportStub.state.reset(at: instant)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clock = HubTransportClock(instant)
        defer { try? FileManager.default.removeItem(at: directory) }
        let route = "/nfl/v1/standings?season=2026"
        _ = try await transport(directory: directory, clock: clock).request(route, force: false)
        HubTransportStub.state.offline = true
        let saved = try await transport(directory: directory, clock: clock).request(route, force: false)
        #expect(saved.date == instant.addingTimeInterval(-120))
        await #expect(throws: (any Error).self) { try await transport(origin: "https://other.fixture.invalid", directory: directory, clock: clock).request(route, force: false) }
        await #expect(throws: (any Error).self) { try await transport(directory: directory, clock: clock).request("/nhl/v1/standings?season=2026", force: false) }
        clock.date = instant.addingTimeInterval(601)
        await #expect(throws: (any Error).self) { try await transport(directory: directory, clock: clock).request(route, force: false) }
    }
    @Test func sourceConflictIsSpecificToOneNHLCareerAndDoesNotOverwriteTheSavedObservation() async throws {
        HubTransportStub.state.reset(at: instant)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = transport(directory: directory)
        let saved = try await service.career(player: 7, sport: .nhl, phase: .regular, force: false)
        HubTransportStub.state.conflictPath = "nhl/seasons/2026/players/7/career/regular"
        do {
            _ = try await service.career(player: 7, sport: .nhl, phase: .regular, force: true)
            Issue.record("A quarantined profile was presented as a successful career")
        } catch let error as LabStatsError {
            #expect(error.isSourceConflict)
            #expect(error.errorDescription?.contains("conflicting statistics") == true)
        }
        _ = try await service.career(player: 8, sport: .nhl, phase: .regular, force: true)
        _ = try await service.career(player: 7, sport: .nhl, phase: .playoffs, force: true)
        _ = try await service.request("/nhl/v1/standings?season=2026", force: true)
        HubTransportStub.state.wrongIdentity = true
        do {
            _ = try await service.career(player: 7, sport: .nhl, phase: .regular, force: true)
            Issue.record("A mismatched notice was accepted")
        } catch let error as LabStatsError {
            #expect(!error.isSourceConflict)
        }
        HubTransportStub.state.wrongIdentity = false
        HubTransportStub.state.conflictPath = nil
        HubTransportStub.state.offline = true
        let retained = try await transport(directory: directory).career(player: 7, sport: .nhl, phase: .regular, force: false)
        #expect(retained.date == saved.date)
        #expect(retained.validity?.freshUntil == saved.validity?.freshUntil)
        #expect(retained.validity?.usableUntil == saved.validity?.usableUntil)
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUB_SHARED_HTTP_ORIGIN"] != nil))
    @MainActor func realHTTPServiceFeedsAllFourExistingCoreAndCurrentStatisticsParsers() async throws {
        let raw = try #require(ProcessInfo.processInfo.environment["HUB_SHARED_HTTP_ORIGIN"])
        let origin = try #require(URL(string: raw))
        #expect(["127.0.0.1", "localhost"].contains(origin.host ?? ""))
        let service = HubStatsTransport(origin: origin, directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let client = BDLClient(credential: { Issue.record("HTTP service read provider credential"); return nil }, shared: service)
        for sport in LabSport.allCases {
            let provider: any NBADataProvider
            switch sport {
            case .nba: provider = BDLProvider(client: client)
            case .nfl: provider = BDLNFLProvider(client: client)
            case .mlb: provider = BDLMLBProvider(client: client)
            case .nhl: provider = BDLNHLProvider(client: client)
            }
            let standings = try await provider.standings(force: true)
            #expect(standings.count == sport.teamCount)
            let schedule = try await provider.schedule(team: sport.defaultTeam.id, force: true)
            #expect(!schedule.games.isEmpty)
            #expect(schedule.games.allSatisfy { $0.home.teamID == sport.defaultTeam.id || $0.away.teamID == sport.defaultTeam.id })
            let played = try #require(schedule.games.first { $0.isFinal || $0.isLive })
            let box = try await provider.box(game: played.id, force: true)
            #expect(box.game.id == played.id && box.teams.count == 2)
            #expect(box.teams.allSatisfy { !$0.players.isEmpty })
            let leaders = try await provider.leaders(team: sport.defaultTeam.id, force: true)
            #expect(!leaders.categories.isEmpty)
            #expect(!leaders.categories.flatMap(\.leaders).isEmpty)
            let leagueLeaders = try await provider.leaders(team: nil, force: false)
            #expect(!leagueLeaders.categories.flatMap(\.leaders).isEmpty)
            if sport != .nba { #expect(!(try await provider.stats(team: sport.defaultTeam.id, force: true)).isEmpty) }
            let owner = NBASession(team: sport.defaultTeam, provider: provider,
                                   playerProvider: BDLPlayers(client: client), nflPlayerProvider: NFLPlayers(client: client),
                                   mlbPlayerProvider: MLBPlayers(client: client), nhlPlayerProvider: NHLPlayers(client: client))
            #expect(await owner.load("leaders", force: true))
            #expect(owner.teamLeaders.value != nil && owner.teamLeaders.validity?.sport == sport)
            #expect(await owner.load("players", force: true))
            #expect(owner.rosterAvailable)
            #expect(await owner.load("player-stats", force: true))
            await owner.refreshBox(played.id)
            #expect(owner.box(played.id).value?.game.id == played.id)
            #expect(owner.box(played.id).validity?.sport == sport)
            if sport == .nfl {
                let fantasy = NFLFantasyProvider(client: client)
                let result = try await fantasy.fetch(force: true)
                #expect(result.complete && !result.players.isEmpty && result.validity?.sport == .nfl)
                let saved = try await fantasy.fetch(force: false)
                #expect(saved.validity?.fetched == result.validity?.fetched)
                let owner = NBASession(team: sport.defaultTeam, provider: provider, fantasyProvider: fantasy)
                #expect(await owner.load("fantasy", force: true))
                #expect(owner.fantasy.value?.validity?.sport == .nfl)
            }
            let team = sport.defaultTeam
            let providerID = try #require(team.bdlID ?? BDLParse.teamIDs.first(where: { $0.value == team.id })?.key)
            let playerID = providerID * 10000 + 1
            switch sport {
            case .nba:
                let players = BDLPlayers(client: client)
                for phase in BDLCareerPhase.allCases {
                    let history = try await players.career(playerID, phase: phase, saved: nil, force: true) { _ in }
                    #expect(history.latestCheckedSeason == BDLParse.season())
                    #expect(history.validity?.sport == sport && history.validity?.isUsable(at: .now) == true)
                    if phase == .regular { #expect(!history.seasons.isEmpty) }
                }
                let totals = try await players.seasonStats(force: true)
                #expect(!totals.stats.isEmpty && totals.validity?.sport == sport)
                let roster = try await players.roster(teamID: team.id, force: true)
                #expect(!roster.players.isEmpty && roster.validity?.sport == sport)
                #expect(try await players.player(playerID).name.hasPrefix("Fixture"))
            case .nfl:
                let players = NFLPlayers(client: client)
                for phase in BDLCareerPhase.allCases {
                    let history = try await players.career(playerID, phase: phase, force: true) { _ in }
                    #expect(history.latestCheckedSeason == BDLParse.season())
                    #expect(history.validity?.sport == sport && history.validity?.isUsable(at: .now) == true)
                    #expect(history.complete)
                    if phase == .regular { #expect(!history.seasons.isEmpty) }
                }
                let totals = try await players.stats(team: team.id, force: true)
                #expect(!totals.stats.isEmpty && totals.validity?.sport == sport)
                let roster = try await players.roster(team: team.id, force: true)
                #expect(!roster.players.isEmpty && roster.validity?.sport == sport)
                #expect(try await players.player(playerID).name.hasPrefix("Fixture"))
            case .mlb:
                let players = MLBPlayers(client: client)
                for phase in BDLCareerPhase.allCases {
                    let history = try await players.career(playerID, phase: phase, force: true) { _ in }
                    #expect(history.latestCheckedSeason == BDLParse.season())
                    #expect(history.validity?.sport == sport && history.validity?.isUsable(at: .now) == true)
                    #expect(history.complete)
                    if phase == .regular { #expect(!history.seasons.isEmpty) }
                }
                let totals = try await players.stats(team: team.id, force: true)
                #expect(!totals.stats.isEmpty && totals.validity?.sport == sport)
                let roster = try await players.roster(team: team.id, force: true)
                #expect(!roster.players.isEmpty && roster.validity?.sport == sport)
                #expect(try await players.player(playerID).name.hasPrefix("Fixture"))
            case .nhl:
                let players = NHLPlayers(client: client)
                for phase in BDLCareerPhase.allCases {
                    let history = try await players.career(playerID, phase: phase, force: true) { _ in }
                    #expect(history.latestCheckedSeason == BDLParse.season())
                    #expect(history.validity?.sport == sport && history.validity?.isUsable(at: .now) == true)
                    #expect(history.complete)
                    if phase == .regular { #expect(!history.seasons.isEmpty) }
                }
                let totals = try await players.stats(team: team.id, force: true)
                #expect(!totals.stats.isEmpty && totals.validity?.sport == sport)
                let roster = try await players.roster(team: team.id, force: true)
                #expect(!roster.players.isEmpty && roster.validity?.sport == sport)
                #expect(try await players.player(playerID).name.hasPrefix("Fixture"))
            }
        }
    }
}

private nonisolated final class HubTransportClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ value: Date) { self.value = value }
    var date: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
private nonisolated final class HubTransportState: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private var instant = Date()
    private var unavailable = false
    private var mismatch = false
    private var crossedIdentity = false
    private var pendingBox = false
    func queueOneBox() { lock.withLock { pendingBox = true } }
    private var conflict: String?
    var requests: [URLRequest] { lock.withLock { recorded } }
    var offline: Bool { get { lock.withLock { unavailable } } set { lock.withLock { unavailable = newValue } } }
    var wrongSport: Bool { get { lock.withLock { mismatch } } set { lock.withLock { mismatch = newValue } } }
    var wrongIdentity: Bool { get { lock.withLock { crossedIdentity } } set { lock.withLock { crossedIdentity = newValue } } }
    var conflictPath: String? { get { lock.withLock { conflict } } set { lock.withLock { conflict = newValue } } }
    func reset(at: Date) { lock.withLock { instant = at; pendingBox = false; unavailable = false; mismatch = false; crossedIdentity = false; conflict = nil; recorded = [] } }
    func body(_ request: URLRequest) throws -> (Data, Int) {
        try lock.withLock {
            recorded.append(request)
            let parts = request.url!.path.split(separator: "/"), sport = String(parts[3])
            let formatter = ISO8601DateFormatter.labStats
            let resource = parts.dropFirst(6).joined(separator: "/")
            if pendingBox && resource == "games/9/box" {
                pendingBox = false
                return (try JSONSerialization.data(withJSONObject: ["sport": sport, "season": 2026, "gameID": 9, "boxRefreshPending": true]), 503)
            }
            if let conflict, request.url!.path.hasSuffix(conflict) {
                let notice: [String: Any] = ["code": "source_conflict", "error": "Career history temporarily unavailable",
                    "conflictID": String(repeating: "a", count: 64), "sport": sport, "season": 2026,
                    "player": crossedIdentity ? 99 : Int(parts[7]) ?? 0, "phase": String(parts.last!)]
                return (try JSONSerialization.data(withJSONObject: notice), 409)
            }
            var rows: [[String: Any]] = [["sport": sport]]
            if request.url?.host == "hawks.fixture.invalid", resource == "standings" {
                rows = (1...30).map { id in
                    ["team": ["id": id, "conference": id <= 15 ? "East" : "West"],
                     "wins": 9, "losses": 6, "conference_rank": (id - 1) % 15 + 1]
                }
            } else if request.url?.host == "hawks.fixture.invalid" {
                rows = []
            } else if sport == "nhl", resource == "players/549/bio" {
                rows = [["id": 549, "full_name": "Verified Goalie", "position_code": "G"]]
            } else if sport == "nfl", resource.hasSuffix("/player-totals/regular") {
                rows = [["player": ["id": Int(parts[7])!, "first_name": "Test", "last_name": "Player"],
                         "season": 2026, "postseason": false, "passing_yards": 210]]
            } else if sport == "nfl", resource.hasSuffix("/defense-games/regular"), parts[7] == "1" {
                return (Data(), 503)
            } else if sport == "nfl", resource.hasSuffix("/defense-games/regular") {
                rows = []
            } else if resource.contains("/career/") {
                let player = Int(parts[7]) ?? 7
                rows = [["player": crossedIdentity ? player + 1 : player, "phase": String(parts.last!), "latestCheckedSeason": 2026]]
            } else if resource.hasSuffix("/box") {
                rows = [["gameID": 9, "game": ["id": crossedIdentity ? 10 : 9, "season": 2026]]]
            }
            let body: [String: Any] = ["schemaVersion": 1, "sport": mismatch ? "other" : sport,
                "season": Int(parts[5]) ?? 2026, "resource": parts.dropFirst(6).joined(separator: "/"), "complete": true, "generation": "1",
                "fetchStartedAt": formatter.string(from: instant.addingTimeInterval(-120)),
                "freshUntil": formatter.string(from: instant.addingTimeInterval(300)),
                "usableUntil": formatter.string(from: instant.addingTimeInterval(600)), "data": rows]
            return (try JSONSerialization.data(withJSONObject: body), unavailable ? 503 : 200)
        }
    }
}
private nonisolated final class HubTransportStub: URLProtocol, @unchecked Sendable {
    static let state = HubTransportState()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (body, status) = try Self.state.body(request)
            var headers = ["Content-Type": "application/json", "Cache-Control": "no-store"]
            if status == 503, let notice = try? JSONDecoder().decode(NBAJSON.self, from: body), notice["boxRefreshPending"].bool {
                headers["X-Hub-Box-Refresh"] = "pending"
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                                               headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
