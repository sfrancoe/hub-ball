import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) @MainActor struct NBAColdHomeStatsTests {
    private func provider(_ directory: URL, spacing: TimeInterval = 0.25) -> BDLProvider {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ColdHomeStatsProtocol.self]
        return BDLProvider(client: BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: spacing,
                                               directory: directory, credential: { "synthetic-test-key" }))
    }
    private func session(_ directory: URL, _ provider: BDLProvider) -> NBASession {
        NBASession(team: .boston, provider: provider, leaderCacheDirectory: directory,
                   scheduleCacheDirectory: directory, standingsCacheDirectory: directory)
    }

    @Test func emptyCacheHomeBecomesReadyBeforeLeagueHistoryWithoutLeagueStatsRequests() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        ColdHomeStatsProtocol.reset()
        let provider = provider(directory)
        let home = session(directory, provider)
        let start = ContinuousClock.now
        home.visible("today", true)
        while home.teamLeaders.value == nil && start.duration(to: .now) < .seconds(2) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let elapsed = start.duration(to: .now)
        #expect(home.teamLeaders.value?.categories.count == 15)
        #expect(home.teamLeaders.value?.categories.first?.leaders.count == 2)
        #expect(home.teamLeaders.value?.categories.first(where: { $0.id == "gamesPlayed" })?.leaders.first?.display == "12")
        #expect(home.teamLeaders.value?.categories.first(where: { $0.id == "avgMinutes" })?.leaders.first?.value == 32.5)
        #expect(elapsed < .seconds(2))
        #expect(home.leagueLeaders.value == nil && home.conferenceLeaders.value == nil)
        let routes = ColdHomeStatsProtocol.routes
        #expect(routes.filter { $0.hasPrefix("/nba/v1/players/active?team_ids[]=2") }.count == 1)
        #expect(routes.filter { $0.contains("season_averages") && $0.contains("player_ids[]=70&player_ids[]=434") }.count == 1)
        #expect(!routes.contains { $0.hasPrefix("/nba/v1/players/active?") && !$0.contains("team_ids[]=") })
        #expect(!routes.contains { $0.contains("season_averages") && !$0.contains("player_ids[]=") })
        home.scheduler.stop(); await provider.cancelPending()
        try await Task.sleep(for: .milliseconds(30))
        print("Cold NBA Home, no saved snapshots: \(elapsed); routes: \(routes)")
    }

    @Test func actualFetchPersistsThenFreshProviderReopensWithoutLeagueRestoreOrNetwork() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        ColdHomeStatsProtocol.reset()
        let firstProvider = provider(directory, spacing: 0)
        let first = session(directory, firstProvider)
        #expect(await first.load("leaders"))
        let observed = try #require(first.teamLeaders.updated)
        // A valid league snapshot must not be restored just to render saved Boston.
        let league = NBASection<NBALeaders>.Saved(date: observed, value: try #require(first.teamLeaders.value))
        await NBAFileCache(name: "nba-bdl-v1-leaders-table-v2-league.json", directory: directory).write(try JSONEncoder().encode(league))
        ColdHomeStatsProtocol.reset()
        let reopened = session(directory, provider(directory, spacing: 0))
        let start = ContinuousClock.now
        while reopened.teamLeaders.value == nil && start.duration(to: .now) < .seconds(1) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(reopened.teamLeaders.value?.categories.count == 15)
        #expect(reopened.teamLeaders.updated == observed && reopened.teamLeaders.savedSnapshot)
        try await Task.sleep(for: .milliseconds(50))
        #expect(reopened.leagueLeaders.value == nil && reopened.conferenceLeaders.value == nil)
        #expect(ColdHomeStatsProtocol.routes.isEmpty)
    }

    @Test func selectedRequestsCoalesceAndForceRefreshBypassesBothResponses() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        ColdHomeStatsProtocol.reset()
        let provider = provider(directory, spacing: 0)
        async let first = provider.leaders(team: "2", force: false)
        async let second = provider.leaders(team: "2", force: false)
        let values = try await (first, second)
        #expect(values.0.categories.count == 15 && values.1.categories.count == 15)
        #expect(ColdHomeStatsProtocol.routes.count == 2)
        _ = try await provider.leaders(team: "2", force: false)
        #expect(ColdHomeStatsProtocol.routes.count == 2)
        _ = try await provider.leaders(team: "2", force: true)
        #expect(ColdHomeStatsProtocol.routes.count == 4)
    }

    @Test func wrongTeamRosterFailsBeforeAnyAveragesRequest() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        ColdHomeStatsProtocol.reset(wrongTeam: true)
        let provider = provider(directory, spacing: 0)
        await #expect(throws: BDLError.self) { try await provider.leaders(team: "2", force: false) }
        #expect(ColdHomeStatsProtocol.routes.count == 1)
    }
}

nonisolated private final class ColdHomeStatsProtocol: URLProtocol, @unchecked Sendable {
    private static let state = NSLock()
    nonisolated(unsafe) private static var requests: [String] = []
    nonisolated(unsafe) private static var wrongTeam = false
    static var routes: [String] { state.withLock { requests } }
    static func reset(wrongTeam: Bool = false) { state.withLock { requests = []; Self.wrongTeam = wrongTeam } }
    private let stopped = NSLock()
    private var cancelled = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped.withLock { cancelled = true } }
    override func startLoading() {
        let url = request.url!
        let route = url.path + "?" + (url.query(percentEncoded: false) ?? "")
        let wrong = Self.state.withLock { Self.requests.append(route); return Self.wrongTeam }
        let page = Int(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "cursor" }?.value ?? "0") ?? 0
        let body: [String: Any]
        let ids = [70, 434]
        if route.contains("players/active") {
            body = ["data": ids.map { ["id": $0, "team": ["id": wrong ? 1 : 2]] }, "meta": [:]]
        } else if route.contains("season_averages") {
            let stats: [String: Any] = ["team_count": 1, "pts": 25, "ast": 5, "reb": 7, "oreb": 2, "dreb": 5,
                                       "blk": 1, "stl": 2, "fg3m": 3, "tov": 2, "pf": 2, "fg_pct": 0.5, "fg3_pct": 0.4, "ft_pct": 0.9, "gp": 12, "min": 32.5]
            let rows = ids.map { ["player": ["id": $0, "first_name": "Cold", "last_name": "Player \($0)"], "stats": stats] as [String: Any] }
            body = ["data": rows, "meta": route.contains("player_ids[]=") || page >= 11 ? [:] : ["next_cursor": page + 1]]
        } else if route.contains("standings?") {
            let file = Bundle(for: ColdHomeStatsProtocol.self).url(forResource: "bdl-standings", withExtension: "json")!
            body = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? ["data": []]
        } else {
            body = ["data": [], "meta": route.contains("postseason=false") && page < 20 ? ["next_cursor": page + 1] : [:]]
        }
        let data = try! JSONSerialization.data(withJSONObject: body)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [self] in
            guard !stopped.withLock({ cancelled }) else { return }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        }
    }
}
