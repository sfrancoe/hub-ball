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
    @Test func publishedBoxOpensWithOneStaticRead() async throws {
        HubTransportStub.state.reset(at: instant)
        let result = try await transport().box(game: 9, sport: .mlb, force: false)
        #expect(try result.json["data"].array.first?["gameID"].number == 9)
        #expect(HubTransportStub.state.requests.map { $0.url!.path } == ["/v1/mlb/seasons/2026/games/9/box.json"])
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
        #expect(await reopened.load("standings"))
        #expect(reopened.standing != nil && reopened.standings.validityMessage == "Updated 2 min ago")
        #expect(reopened.standings.isFresh)
    }

    @Test @MainActor func nflGamesRefreshLoadsLeagueRecordsInBothScheduleLayouts() async throws {
        let now = Date()
        HubTransportStub.state.reset(at: now)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = transport(origin: "https://nfl-games.fixture.invalid", directory: directory, clock: HubTransportClock(now))
        let client = BDLClient(directory: directory, credential: { nil }, shared: service)
        let session = NBASession(team: LabSport.nfl.defaultTeam, provider: BDLNFLProvider(client: client),
                                 standingsCacheDirectory: directory, screenService: service)
        session.scheduler.setBackground(true)
        session.visible("games", true)
        defer { session.visible("games", false) }

        await session.refresh("games")
        #expect(session.standings.value?.count == 32)
        #expect(session.standing.map { LabSport.nfl.record($0) } == "5–4–1")
        #expect(HubTransportStub.state.requests.contains { $0.url?.path.hasSuffix("/teams/1/home.json") == true })

        session.setLeagueCalendarVisible(true)
        await session.refresh("games")
        #expect(HubTransportStub.state.requests.contains { $0.url?.path.hasSuffix("/standings.json") == true })
        let opponent = try #require(session.standings.value?.first { $0.id != session.team.id && $0.conference == "NFC" })
        #expect(LabSport.nfl.record(opponent) == "6–4–1")
    }

    @Test func mapsFiniteRoutesForAllFourSportsAndRejectsProviderProxyShapes() throws {
        for sport in LabSport.allCases {
            let route = try HubStatsRoute("/\(sport.key)/v1/games?team_ids[]=2&seasons[]=2026&per_page=100", now: instant)
            #expect(route.path == "v1/\(sport.key)/seasons/2026/teams/2/home.json")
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
        #expect(requests.allSatisfy { $0.url?.host == "hub.fixture.invalid" && $0.url?.path.hasPrefix("/v1/") == true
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
        let retained = try await service.request(route, force: true)
        #expect(retained.validity?.sport == .nba)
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
            let retained = try await service.box(game: 9, sport: sport, force: true)
            #expect(try retained.json["data"].array.first?["game"]["id"].number == 9)
            HubTransportStub.state.wrongIdentity = false
            _ = try await service.box(game: 9, sport: sport, force: false)
        }
        clock.date = instant.addingTimeInterval(601)
        #expect(try await service.career(player: 7, sport: .nfl, phase: .regular, force: false).validity?.isFresh(at: clock.date) == false)
        #expect(try await service.box(game: 9, sport: .nhl, force: false).validity?.isUsable(at: clock.date) == true)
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
        clock.date = instant.addingTimeInterval(3600)
        let stale = try await transport(directory: directory, clock: clock).request(route, force: false)
        #expect(stale.validity?.message(at: clock.date) == "Updated 62 min ago · Stale")
    }
    @Test func aMissingCareerFileDoesNotReplaceAPreviouslyPublishedPhase() async throws {
        HubTransportStub.state.reset(at: instant)
        let store = transport()
        let first = try await store.career(player: 7, sport: .nhl, phase: .regular, force: true)
        HubTransportStub.state.offline = true
        let saved = try await store.career(player: 7, sport: .nhl, phase: .regular, force: true)
        #expect(saved.date == first.date)
        await #expect(throws: (any Error).self) { try await store.career(player: 7, sport: .nhl, phase: .playoffs, force: false) }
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
            let owner = NBASession(team: sport.defaultTeam, provider: provider,
                                   playerProvider: BDLPlayers(client: client), nflPlayerProvider: NFLPlayers(client: client),
                                   mlbPlayerProvider: MLBPlayers(client: client), nhlPlayerProvider: NHLPlayers(client: client),
                                   fantasyProvider: NFLFantasyProvider(client: client), screenService: service)
            await owner.refresh("today")
            #expect(owner.standing != nil && owner.standings.value?.count == sport.teamCount)
            #expect(owner.schedule.value?.games.isEmpty == false && owner.scoreboard.value != nil)
            #expect(owner.teamLeaders.value?.categories.flatMap(\.leaders).isEmpty == false)
            #expect(await owner.load("players", force: true))
            #expect(owner.rosterAvailable)
            #expect(await owner.load("player-stats", force: true))
            let played = try #require(owner.schedule.value?.games.first { $0.isFinal || $0.isLive })
            await owner.refreshBox(played.id)
            #expect(owner.box(played.id).value?.teams.count == 2)
            if sport == .nfl { #expect(await owner.load("fantasy", force: true)) }
            owner.scheduler.setBackground(true)
            owner.visible("stats", true)
            #expect(await owner.load("conference-leaders", force: true))
            #expect(owner.leagueLeaders.value?.categories.flatMap(\.leaders).isEmpty == false)
            owner.visible("stats", false)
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
            let parts = request.url!.deletingPathExtension().path.split(separator: "/")
            let sport = String(parts[1]), screen = parts.dropFirst(4).joined(separator: "/")
            let season = Int(parts[3]) ?? 2026
            let formatter = ISO8601DateFormatter.labStats
            var sections: [String:Any] = [:]
            func section(_ name: String, _ rows: [[String:Any]]) {
                sections[name] = ["schemaVersion":1,"sport":sport,"season":season,"resource":name,"complete":true,"generation":"1",
                    "fetchStartedAt":formatter.string(from: instant.addingTimeInterval(-120)),
                    "freshUntil":formatter.string(from: instant.addingTimeInterval(300)),
                    "usableUntil":formatter.string(from: instant.addingTimeInterval(600)),"data":rows] as [String:Any]
            }
            if request.url?.host == "nfl-games.fixture.invalid", screen == "standings" || screen.hasSuffix("/home") {
                let rows: [[String: Any]] = LabSport.nfl.teams.map { team in
                    ["team": ["id": team.bdlID!, "name": team.name, "conference": team.conference],
                     "wins": screen == "standings" ? 6 : 5, "losses": 4, "ties": 1, "season": season]
                }
                section("standings", rows)
            } else if sport == "nfl", screen.hasSuffix("/home"), let id = Int(parts[5]) {
                section("teams/\(id)/player-totals/regular", [["player":["id":id,"first_name":"Test","last_name":"Player"],
                    "season":2026,"postseason":false,"passing_yards":210]])
                if id != 1 { section("teams/\(id)/defense-games/regular",[]) }
            } else if request.url?.host == "hawks.fixture.invalid", screen == "standings" {
                section("standings",(1...30).map { id in ["team":["id":id,"conference":id<=15 ? "East":"West"],"wins":9,"losses":6,"conference_rank":(id-1)%15+1] })
            } else if screen == "players/549/bio" {
                section(screen,[["id":549,"full_name":"Verified Goalie","position_code":"G"]])
            } else if screen.contains("/career/") {
                section(screen,[["player":crossedIdentity ? 99 : Int(parts[5])!, "phase":String(parts.last!), "latestCheckedSeason":2026]])
            } else if screen.hasSuffix("/box") {
                section(screen,[["gameID":9,"game":["id":crossedIdentity ? 10 : 9,"season":2026]]])
            } else { section(screen,[["sport":sport]]) }
            let body: [String:Any] = ["schemaVersion":1,"sport":mismatch ? "other":sport,"season":season,"screen":screen,
                "generatedAt":formatter.string(from:instant),"sourceFetchedAt":formatter.string(from:instant.addingTimeInterval(-120)),"sections":sections]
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
