import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct NFLFantasyTests {
    private let season = 2026
    private var now: Date { NBAParse.date("2026-11-16T12:00:00Z")! }
    private func json(_ value: Any) throws -> NBAJSON { try NBAParse.json(JSONSerialization.data(withJSONObject: value)) }
    private func team(_ id: Int) -> [String: Any] {
        let local = LabSport.nfl.team(BDLNFLParse.teamIDs[id]!)!
        return ["id": id, "name": local.name, "conference": local.conference]
    }
    private func game(_ week: Int) -> [String: Any] {
        ["id": week, "season": season, "postseason": false, "week": week, "date": "2026-09-0\(week)T12:00:00Z",
         "status_state": "final", "home_team": team(1), "visitor_team": team(3)]
    }
    private func row(_ id: Int, week: Int, teamID: Int = 1, position: String = "WR", ppr: Double = 10, half: Double = 8) -> [String: Any] {
        ["id": id * 10 + week, "season": season, "week": week, "team": team(teamID), "game": ["id": week],
         "player": position == "DST" ? NSNull() : ["id": id, "first_name": "Player", "last_name": String(id)],
         "position": position, "collected_at": "2026-11-16T10:00:00Z",
         "fantasy_points": [("ppr", ppr), ("half_ppr", half), ("standard", half - 2)].map { key, value in
             ["scoring_format": ["key": key, "season": season], "total_points": value] as [String: Any]
         }]
    }
    private func games() throws -> [NFLFantasyGame] { try NFLFantasyParse.games([json(game(1)), json(game(2))], season: season) }
    private func snapshot() throws -> NFLFantasySnapshot {
        let games = try games()
        return try NFLFantasyParse.snapshot(season: season, games: games, expected: [1, 2], weeks: [
            1: NFLFantasyParse.players([json(row(7, week: 1, ppr: 0)), json(row(8, week: 1, ppr: -2)),
                                       json(row(99, week: 1, position: "DST", ppr: -3))], season: season, week: 1, games: games),
            2: NFLFantasyParse.players([json(row(7, week: 2, teamID: 3, ppr: 20, half: 15))], season: season, week: 2, games: games)])
    }
    @Test func totalsAveragesFormatsZeroesMissingAndTradedPlayers() throws {
        let snapshot = try snapshot(), player = try #require(snapshot.players.first { $0.id == "bdl-nfl-7" })
        #expect(snapshot.complete && snapshot.players.count == 3)
        #expect(player.value("1", scoring: .ppr) == 0)
        #expect(player.value("total", scoring: .ppr) == 20)
        #expect(player.value("average", scoring: .ppr) == 10)
        #expect(player.value("2", scoring: .halfPPR) == 15)
        #expect(player.value("3", scoring: .ppr) == nil)
        #expect(snapshot.display(player, column: "3", scoring: .ppr) == "—")
        #expect(player.teamID == BDLNFLParse.teamIDs[3])
        let patriots = LabSport.nfl.defaultTeam, buffalo = try #require(LabSport.nfl.team(BDLNFLParse.teamIDs[3]!))
        #expect(!snapshot.rows(team: patriots, scope: 0, position: "Players", search: "", scoring: .ppr, sort: "total", ascending: false).contains { $0.id == player.id })
        #expect(snapshot.rows(team: buffalo, scope: 0, position: "WR", search: "7", scoring: .ppr, sort: "total", ascending: false).map(\.id) == [player.id])
        let defense = snapshot.rows(team: patriots, scope: 2, position: "DST", search: "", scoring: .ppr, sort: "total", ascending: false)
        #expect(defense.count == 1 && defense[0].value("total", scoring: .ppr) == -3)
    }
    @Test func estimateReplacesOneGameAndYieldsToAnOfficialCorrection() throws {
        let original = try snapshot()
        let old = try #require(original.games.first { $0.week == 2 })
        let live = NFLFantasyGame(id: old.id, week: old.week, teams: old.teams, date: old.date, state: "in_progress")
        let waiting = NFLFantasySnapshot(season: season, games: [live], loadedWeeks: original.loadedWeeks,
                                         expectedWeeks: original.expectedWeeks, players: original.players)
        let estimated = try NFLFantasyParse.players([json(row(7, week: 2, teamID: 3, ppr: 24))], season: season, week: 2, games: [live])
        let moving = waiting.including([.init(game: live, finalObserved: nil, observed: now, players: estimated)])
        let player = try #require(moving.players.first { $0.id == "bdl-nfl-7" })
        #expect(player.weeks[2]?.count == 1)
        #expect(player.value("total", scoring: .ppr) == 24)
        #expect(moving.display(player, column: "2", scoring: .ppr).hasPrefix("~"))
        let final = original.including([.init(game: old, finalObserved: now.addingTimeInterval(-10800), observed: now, players: estimated)])
        let corrected = try #require(final.players.first { $0.id == player.id })
        #expect(corrected.value("total", scoring: .ppr) == 20)
        #expect(final.display(corrected, column: "2", scoring: .ppr).hasPrefix("20"))
    }

    @Test @MainActor func visibleFantasyUsesSharedLiveFileAndFallsBackToOfficialResults() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FantasyStub.self]
        let origin = URL(string: "https://fantasy.fixture.invalid")!
        let shared = HubStatsTransport(origin: origin, api: APIClient(session: URLSession(configuration: config)), directory: directory)
        let provider = NFLFantasyProvider(client: BDLClient(directory: directory, credential: { nil }, shared: shared), season: season, directory: directory)
        let session = NBASession(team: LabSport.nfl.defaultTeam, leaderCacheDirectory: directory, fantasyProvider: provider, screenService: shared)
        #expect(session.jobs("stats") == ["leaders", "conference-leaders"])
        #expect(session.jobs("fantasy") == ["fantasy", "fantasy-live"])
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = format.string(from: .now.addingTimeInterval(-10))
        let expiry = format.string(from: .now.addingTimeInterval(86400))
        func screen(_ name: String, _ parts: [String: [Any]], generation: String) -> [String: Any] {
            let sections = parts.map { key, rows in
                (key, ["sport": "nfl", "season": season, "schemaVersion": 1, "complete": true, "resource": key,
                       "generation": generation, "fetchStartedAt": stamp, "freshUntil": expiry, "usableUntil": expiry, "data": rows] as [String: Any])
            }
            return ["schemaVersion": 1, "sport": "nfl", "season": season, "screen": name, "generatedAt": stamp,
                    "sections": Dictionary(uniqueKeysWithValues: sections)]
        }
        var matchup = game(1)
        matchup["status_state"] = "in_progress"
        let prefix = "/v1/nfl/seasons/2026/"
        let base = screen("fantasy", ["games": [matchup], "fantasy/weeks/1": [row(7, week: 1, ppr: 4)]], generation: "10")
        func feed(_ score: Double, version: String) -> [String: Any] {
            let live = ["game": matchup, "observed": stamp, "rows": [row(7, week: 1, ppr: score)]] as [String: Any]
            return screen("fantasy-live", ["fantasy-live": [live]], generation: version)
        }
        FantasyStub.reset([prefix + "fantasy.json": base, prefix + "fantasy-live.json": feed(10, version: "11")])
        #expect(await session.load("fantasy-live", force: true))
        #expect(await session.load("fantasy", force: true))
        #expect(session.displayedFantasy?.players.first?.value("1", scoring: .ppr) == 10)
        FantasyStub.reset([prefix + "fantasy-live.json": feed(16, version: "12")])
        #expect(await session.load("fantasy-live", force: true))
        #expect(session.displayedFantasy?.players.first?.value("total", scoring: .ppr) == 16)
        #expect(FantasyStub.count == 1)
        FantasyStub.reset([prefix + "fantasy-live.json": screen("fantasy-live", ["fantasy-live": []], generation: "13")])
        #expect(await session.load("fantasy-live", force: true))
        #expect(session.displayedFantasy?.players.first?.value("1", scoring: .ppr) == 4)
    }

    @Test func sortingRanksBeforeLimitsAndKeepsMissingAfterNegativeNumbers() throws {
        let snapshot = try snapshot(), team = LabSport.nfl.defaultTeam
        let descending = snapshot.rows(team: team, scope: 2, position: "Players", search: "", scoring: .ppr, sort: "2", ascending: false)
        let ascending = snapshot.rows(team: team, scope: 1, position: "Players", search: "", scoring: .ppr, sort: "2", ascending: true)
        #expect(descending.map(\.id) == ["bdl-nfl-7", "bdl-nfl-8"])
        #expect(ascending.map(\.id) == descending.map(\.id))
        #expect(snapshot.rows(team: team, scope: 2, position: "Players", search: "", scoring: .ppr, sort: "1", ascending: true).first?.id == "bdl-nfl-8")
    }
    @Test func byeRequiresACompleteTeamScheduleAndNeverReplacesZero() throws {
        let base = try snapshot(), player = base.players.first { $0.id == "bdl-nfl-7" }!
        let schedule = (1...18).filter { $0 != 3 }.map { NFLFantasyGame(id: $0, week: $0, teams: [player.teamID, "17"], date: now, state: "final") }
        let snapshot = NFLFantasySnapshot(season: season, games: schedule, loadedWeeks: [1,2], expectedWeeks: [1,2], players: [player])
        #expect(snapshot.display(player, column: "3", scoring: .ppr) == "BYE")
        #expect(snapshot.display(player, column: "1", scoring: .ppr).hasPrefix("0"))
    }
    @Test func invalidIdentitySeasonGameAndConflictingDuplicatesCannotInflateTotals() throws {
        let games = try games(), valid = row(7, week: 1)
        let duplicate = try NFLFantasyParse.players([json(valid), json(valid)], season: season, week: 1, games: games)
        #expect(duplicate.count == 1 && duplicate[0].weeks[1]?.count == 1)
        for change: [String: Any] in [["season": 2025], ["week": 2], ["game": ["id": 99]], ["team": team(33)], ["fantasy_points": []]] {
            let wrong = valid.merging(change) { _, new in new }
            #expect(throws: BDLError.self) { try NFLFantasyParse.players([json(wrong)], season: season, week: 1, games: games) }
        }
        #expect(throws: BDLError.self) { try NFLFantasyParse.players([json(valid), json(row(7, week: 1, ppr: 99))], season: season, week: 1, games: games) }
    }
    private func routes() -> [String: Any] {
        ["/nfl/v1/games?seasons[]=2026&season_types[]=2&per_page=100": ["data": [game(1),game(2)]],
         "/nfl/v1/fantasy/weekly_stats?season=2026&week=2&per_page=100": ["data": [row(7, week: 2)], "meta": ["next_cursor": 55]],
         "/nfl/v1/fantasy/weekly_stats?season=2026&week=2&per_page=100&cursor=55": ["data": [row(8, week: 2)]],
         "/nfl/v1/fantasy/weekly_stats?season=2026&week=1&per_page=100": ["data": [row(7, week: 1)]]]
    }
    private func provider(directory: URL) -> NFLFantasyProvider {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FantasyStub.self]
        let client = BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0, directory: directory, credential: { "fixture" })
        let date = now
        return NFLFantasyProvider(client: client, season: season, directory: directory, now: { date })
    }
    @Test @MainActor func paginationCachesForceRefreshAndFailureRetainsThePreviousSnapshot() async throws {
        FantasyStub.reset(routes())
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let provider = provider(directory: directory)
        let section = NBASection<NFLFantasySnapshot>(key: "test-fantasy", directory: directory)
        #expect(await section.load { try await provider.fetch(force: false) })
        #expect(section.value?.complete == true && section.value?.players.count == 2)
        #expect(FantasyStub.count == 4)
        _ = try await provider.fetch(force: false)
        #expect(FantasyStub.count == 4)
        _ = try await provider.fetch(force: true)
        #expect(FantasyStub.count == 8)
        let restored = NBASection<NFLFantasySnapshot>(key: "test-fantasy", directory: directory)
        await restored.restore()
        #expect(restored.value?.players.count == 2)
        FantasyStub.reset([:], status: 503)
        #expect(await section.load { try await provider.fetch(force: true) } == false)
        #expect(section.value?.players.count == 2 && section.error != nil)
        FantasyStub.reset(routes())
        let owner = NBASession(team: LabSport.nfl.defaultTeam, provider: BDLNFLProvider.shared, leaderCacheDirectory: directory, fantasyProvider: provider)
        #expect(await owner.load("fantasy", force: true))
        #expect(owner.fantasy.value?.complete == true)
    }
    @Test func failedPaginationDoesNotCacheAnIncompleteWeek() async throws {
        var incomplete = routes()
        incomplete["/nfl/v1/fantasy/weekly_stats?season=2026&week=2&per_page=100&cursor=55"] = nil
        FantasyStub.reset(incomplete)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let provider = provider(directory: directory)
        await #expect(throws: (any Error).self) { try await provider.fetch(force: false) }
        let cache = NBAFileCache(name: "nba-nfl-fantasy-week-v1-2026-2.json", directory: directory)
        #expect(await cache.read() == nil)
        FantasyStub.reset(routes())
        let repaired = try await provider.fetch(force: false)
        #expect(repaired.complete && repaired.players.count == 2)
    }
    @Test func cancellationStopsBeforeDownloadingTheNextWeek() async throws {
        FantasyStub.reset(routes())
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let provider = provider(directory: directory)
        let task = Task {
            try await provider.fetch(force: true) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(FantasyStub.count == 3) // Schedule and both pages of the latest week only.
    }
    @Test func recordedLiveFantasyPagesUseNativeProvider() async throws {
        guard let path = ProcessInfo.processInfo.environment["HUB_FANTASY_FIXTURE_PATH"] else { return }
        let routes = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        FantasyStub.reset(routes)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FantasyStub.self]
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let client = BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0, directory: directory, credential: { "fixture" })
        let provider = NFLFantasyProvider(client: client, season: 2026, directory: directory)
        let snapshot = try await provider.fetch(force: true)
        #expect(snapshot.complete && snapshot.loadedWeeks.count >= 10)
        #expect(Set(snapshot.players.map(\.teamID)).count == 32)
        #expect(snapshot.players.count > 300)
        let bytes = try JSONEncoder().encode(snapshot)
        #expect(bytes.count < 2_097_152)
    }
}

private nonisolated final class FantasyStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [String: Any] = [:]
    nonisolated(unsafe) private static var requests = 0
    nonisolated(unsafe) private static var status = 200
    static var count: Int { lock.withLock { requests } }
    static func reset(_ routes: [String: Any], status: Int = 200) { lock.withLock { self.routes = routes; requests = 0; self.status = status } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let (data, code): (Data, Int) = Self.lock.withLock {
            Self.requests += 1
            let route = url.path + (url.query.map { "?" + ($0.removingPercentEncoding ?? $0) } ?? "")
            let payload = Self.routes[route]
            return ((try? JSONSerialization.data(withJSONObject: payload ?? ["data": []])) ?? Data(), payload == nil && Self.status == 200 ? 404 : Self.status)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
