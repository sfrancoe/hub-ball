import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) @MainActor struct NHLHomeLoadingTests {
    private func provider(_ directory: URL, spacing: TimeInterval = 0) -> BDLNHLProvider {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NHLHomeProtocol.self]
        let client = BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: spacing,
                               directory: directory, credential: { "synthetic-test-key" })
        return BDLNHLProvider(client: client, players: NHLPlayers(client: client, directory: directory, season: 2026), season: 2026)
    }
    private func session(_ directory: URL, _ provider: BDLNHLProvider, team: String = "25") -> NBASession {
        NBASession(team: LabSport.nhl.team(team)!, provider: provider, leaderCacheDirectory: directory,
                   scheduleCacheDirectory: directory, standingsCacheDirectory: directory)
    }
    private func saved(_ directory: URL, date: Date = Date().addingTimeInterval(-7200)) async throws -> NBASection<NBALeaders>.Saved {
        let value = NBALeaders(season: "2026–27", categories: NHLPlayerStat.allCases.map {
            NBALeaderCategory(id: $0.rawValue, label: $0.label, abbreviation: $0.title, leaders: [
                NBALeader(id: "bdl-nhl-7", name: "Saved Duck", teamID: "25", display: "42", value: 42)
            ])
        })
        let saved = NBASection<NBALeaders>.Saved(date: date, value: value)
        await NBAFileCache(name: "nba-nhl-bdl-v1-leaders-table-v2-25.json", directory: directory).write(try JSONEncoder().encode(saved))
        return saved
    }
    @Test func sharedBruinsPointsAppearWhenAnotherMetricIsUnavailable() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        NHLHomeProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NHLHomeProtocol.self]
        let shared = HubStatsTransport(origin: URL(string: "https://home.fixture.invalid")!,
                                      api: APIClient(session: URLSession(configuration: config)), directory: directory)
        let client = BDLClient(directory: directory, credential: { nil }, shared: shared)
        let provider = BDLNHLProvider(client: client, players: NHLPlayers(client: client, directory: directory))
        let home = NBASession(team: LabSport.nhl.team("1")!, provider: provider, leaderCacheDirectory: directory, screenService: shared)
        await home.load("leaders")
        let rows = home.teamLeaders.value?.categories.first { $0.id == "points" }?.leaders ?? []
        #expect(NHLHomeProtocol.routes == ["/v1/nhl/seasons/2026/teams/51/home.json?"])
        #expect(rows.map(\.name) == ["Synthetic Bruin"])
        #expect(rows.first?.value == 20)
        #expect(home.teamLeaders.validity?.isUsable(at: .now) == true)
        #expect(home.teamLeaders.value?.categories.first { $0.id == "goals" }?.leaders.isEmpty == true)
        #expect(await provider.players.cachedLeague() == nil)
    }

    @Test func firstAnaheimColumnsAppearBeforeUnrelatedStatsAndRosterWithRealPacing() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        NHLHomeProtocol.reset()
        let provider = provider(directory, spacing: 0.25), home = session(directory, provider)
        let load = Task { await home.load("leaders") }
        let start = ContinuousClock.now
        func value(_ key: String) -> Double? { home.teamLeaders.value?.categories.first { $0.id == key }?.leaders.first { $0.id == "bdl-nhl-7" }?.value }
        while value("shots") == nil && start.duration(to: .now) < .seconds(3) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(value("points") == 20 && value("games_played") == 10 && value("shots") == 45)
        #expect(start.duration(to: .now) < .seconds(3))
        #expect(home.teamLeaders.loading && value("time_on_ice") == nil)
        #expect(!NHLHomeProtocol.routes.contains { $0.contains("/players?") })
        #expect(home.leagueLeaders.value == nil && home.conferenceLeaders.value == nil)
        load.cancel(); await provider.cancelPending(); _ = await load.value
        #expect(await provider.players.cachedLeague() == nil, "Partial columns must never count as a complete league cache")
        let observation = home.teamLeaders.updated
        NHLHomeProtocol.reset(unavailable: true)
        let reopened = session(directory, self.provider(directory))
        let reopen = ContinuousClock.now
        while reopened.teamLeaders.value == nil && reopen.duration(to: .now) < .seconds(1) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(reopened.teamLeaders.value?.categories.first { $0.id == "points" }?.leaders.first?.value == 20)
        #expect(reopened.teamLeaders.updated == observation && reopened.teamLeaders.savedSnapshot)
        #expect(NHLHomeProtocol.routes.isEmpty)
    }
    @Test func openingOrSwitchingToAnaheimRestoresItsTableWithoutVisibilityOrNetwork() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        NHLHomeProtocol.reset(unavailable: true)
        let snapshot = try await saved(directory)
        let provider = provider(directory)
        for _ in 0..<2 {
            let home = session(directory, provider)
            let start = ContinuousClock.now
            while home.teamLeaders.value == nil && start.duration(to: .now) < .seconds(1) { try await Task.sleep(for: .milliseconds(5)) }
            #expect(home.teamLeaders.value?.categories.count == NHLPlayerStat.allCases.count)
            #expect(home.teamLeaders.updated == snapshot.date && home.teamLeaders.savedSnapshot)
            #expect(home.leagueLeaders.value == nil && home.conferenceLeaders.value == nil)
        }
        #expect(NHLHomeProtocol.routes.isEmpty)
    }
    @Test func fullDownloadCoalescesAndForceRefreshFailureKeepsCompleteSavedTable() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        NHLHomeProtocol.reset()
        let provider = provider(directory), home = session(directory, provider)
        async let selected = home.load("leaders")
        async let league = provider.leaders(team: nil, force: false)
        let (success, feed) = try await (selected, league)
        #expect(success && feed.categories.count == NHLPlayerStat.allCases.count)
        #expect(NHLHomeProtocol.routes.count == Set(NHLPlayerStat.allCases.map(\.apiKey)).count + 1)
        #expect(home.teamLeaders.value?.categories.first { $0.id == "points" }?.leaders.first?.teamID == "25")
        #expect(home.teamLeaders.value?.categories.first { $0.id == "wins" }?.leaders.first?.id == "bdl-nhl-8")
        let complete = try #require(await provider.players.cachedLeague())
        #expect(complete.players.count == 3 && complete.stats.count == 3)
        let priorDate = home.teamLeaders.updated
        NHLHomeProtocol.reset(failAfterPrimary: true)
        #expect(await home.load("leaders", force: true) == false)
        #expect(home.teamLeaders.value?.categories.first { $0.id == "shots" }?.leaders.first?.value == 45)
        #expect(home.teamLeaders.updated == priorDate)
        #expect(await provider.players.cachedLeague()?.date == complete.date)
        #expect(NHLHomeProtocol.routes.first?.contains("type=points") == true)
    }
    @Test func boundedEvictionKeepsAnaheimAndLeagueSnapshotsButRejectsExpiredTable() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await saved(directory)
        let league = NBAFileCache(name: "nba-nhl-bdl-league-v1-2026.json", directory: directory)
        await league.write(Data("retained complete league".utf8))
        for index in 0..<140 {
            await NBAFileCache(name: "nba-nhl-bdl-career-v1-noise-\(index).json", directory: directory).write(Data("synthetic profile".utf8))
        }
        #expect(await NBAFileCache(name: "nba-nhl-bdl-v1-leaders-table-v2-25.json", directory: directory).read() != nil)
        #expect(await league.read() != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("nba-") }.count <= 128)
        _ = try await saved(directory, date: Date().addingTimeInterval(-8 * 86400))
        NHLHomeProtocol.reset(unavailable: true)
        let home = session(directory, provider(directory))
        try await Task.sleep(for: .milliseconds(100))
        #expect(home.teamLeaders.value == nil && NHLHomeProtocol.routes.isEmpty)
    }
}

private nonisolated final class NHLHomeProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var requests: [String] = []
    nonisolated(unsafe) private static var unavailable = false
    nonisolated(unsafe) private static var failAfterPrimary = false
    static var routes: [String] { lock.withLock { requests } }
    static func reset(unavailable: Bool = false, failAfterPrimary: Bool = false) {
        lock.withLock { requests = []; Self.unavailable = unavailable; Self.failAfterPrimary = failAfterPrimary }
    }
    private let stopped = NSLock()
    private var cancelled = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped.withLock { cancelled = true } }
    override func startLoading() {
        let url = request.url!, route = url.path + "?" + (url.query(percentEncoded: false) ?? "")
        let shared = url.host == "home.fixture.invalid"
        let key = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "type" }?.value
        let fail = Self.lock.withLock {
            Self.requests.append(route)
            return Self.unavailable || (Self.failAfterPrimary && key != "points") || (shared && url.path != "/v1/nhl/seasons/2026/teams/51/home.json")
        }
        let roster: [[String: Any]] = [
            ["id": 7, "full_name": "Synthetic Duck", "position_code": "C", "teams": [["id": 56, "season": 2026]]],
            ["id": 8, "full_name": "Synthetic Goalie", "position_code": "G", "teams": [["id": 56, "season": 2026]]],
            ["id": 9, "full_name": "Synthetic Bruin", "position_code": "C", "teams": [["id": 51, "season": 2026]]]
        ]
        let data: [[String: Any]]
        if let key {
            data = roster.map { player in
                ["player": shared ? player.filter { $0.key != "teams" } : player, "name": key, "value": ["points": 20, "games_played": 10, "goals": 8, "assists": 12, "shots": 45][key] ?? 0,
                 "season": 2026, "postseason": false]
            }
        } else { data = roster }
        var envelope: [String: Any] = ["data": data, "meta": [:]]
        if shared {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let now = Date()
            let fetched = formatter.string(from: now.addingTimeInterval(-1))
            let meta: [String: Any] = ["sport": "nhl", "season": 2026, "schemaVersion": 1,
                "complete": true, "generation": "12", "fetchStartedAt": fetched,
                "freshUntil": formatter.string(from: now.addingTimeInterval(600)),
                "usableUntil": formatter.string(from: now.addingTimeInterval(3600))]
            let bruins = Array(roster.suffix(1))
            let points: [[String: Any]] = [["player": ["id": 9], "name": "points", "value": 20, "season": 2026, "postseason": false]]
            var sections: [String: Any] = [:]
            for (name, rows) in [("players", bruins), ("teams/51/roster", bruins), ("player-statistics/points", points)] {
                sections[name] = meta.merging(["resource": name, "data": rows]) { _, updated in updated }
            }
            envelope = ["schemaVersion": 1, "screen": "teams/51/home", "sport": "nhl", "season": 2026,
                        "generatedAt": fetched, "sourceFetchedAt": fetched, "sections": sections]
        }
        let body = try! JSONSerialization.data(withJSONObject: envelope)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.075) { [self] in
            guard !stopped.withLock({ cancelled }) else { return }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: fail ? 503 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
        }
    }
}
