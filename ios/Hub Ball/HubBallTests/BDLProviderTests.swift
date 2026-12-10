import Foundation
import CryptoKit
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct BDLProviderTests {
    private func fixture(_ name: String) throws -> NBAJSON {
        let url = try #require(Bundle(for: BDLFixtureToken.self).url(forResource: "bdl-" + name, withExtension: "json"))
        return try NBAParse.json(Data(contentsOf: url))
    }
    @Test func scheduleGetsNextSlotAndCancelledWaitersDoNotConsumeIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = BDLRequestGate(spacing: 0.08, directory: directory)
        let first = Date()
        try await gate.enter(priority: 10)
        #expect(Date().timeIntervalSince(first) < 0.06) // No unconditional startup wait.
        await gate.started()
        let order = BDLOrderProbe()
        let background = Task {
            try await gate.enter(priority: 10); await order.append("leaders"); await gate.started()
        }
        let cancelled = Task {
            try await gate.enter(priority: 200); await order.append("cancelled"); await gate.started()
        }
        let schedule = Task {
            try await gate.enter(priority: BDLRequestGate.priority("/nba/v1/games?team_ids[]=18&seasons[]=2026"))
            await order.append("schedule"); await gate.started()
        }
        cancelled.cancel()
        try await schedule.value; try await background.value
        _ = try? await cancelled.value
        #expect(await order.values == ["schedule", "leaders"])
    }
    @Test func relaunchHonorsOnlyTheRemainingCooldown() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = BDLRequestGate(spacing: 0.15, directory: directory)
        try await gate.enter(priority: 100); await gate.started()
        let restarted = BDLRequestGate(spacing: 0.15, directory: directory)
        let start = Date()
        try await restarted.enter(priority: 100)
        #expect(Date().timeIntervalSince(start) >= 0.12)
        await restarted.started()
    }
    @Test func paidLaunchDoesNotInheritLegacyTrialDelay() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Date().addingTimeInterval(13)).write(
            to: directory.appending(path: "nba-bdl-request-gate.json"))
        let gate = BDLRequestGate(spacing: 0.01, directory: directory)
        let start = Date()
        try await gate.enter(priority: 80)
        #expect(Date().timeIntervalSince(start) < 1)
        await gate.started()
    }

    @Test func paidPacingKeepsProviderBackoffAcrossRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = BDLRequestGate(spacing: 0.01, directory: directory)
        try await gate.enter(priority: 80)
        await gate.started()
        await gate.backOff(seconds: 0.2)
        let restarted = BDLRequestGate(spacing: 0.005, directory: directory)
        let start = Date()
        try await restarted.enter(priority: 80)
        #expect(Date().timeIntervalSince(start) >= 0.15)
        await restarted.started()
    }

    @Test func incompleteCachedPagesNeverBecomeACompleteSchedule() async throws {
        BDLStub.reset(paginate: true)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [BDLStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = BDLClient(api: APIClient(session: session), spacing: 0, directory: directory, credential: { "test-key" })
        let route = "/nba/v1/games?team_ids[]=18&per_page=100"
        _ = try await client.request(route, ttl: 0, force: false)
        #expect(try await client.cachedPages(route, maxAge: 3600) == nil)
        #expect(BDLStub.requests.count == 1)
        _ = try await client.pages(route, ttl: 3600, force: false)
        let saved = try #require(try await client.cachedPages(route, maxAge: 3600))
        #expect(saved.rows.count == 2 && BDLStub.requests.count == 2)
    }
    @Test @MainActor func savedScheduleAppearsBeforeQueuedRefreshFinishes() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let section = NBASection<NBASchedule>(key: "bdl-saved-schedule", directory: directory)
        let games = try fixture("schedule")["data"].array.map(BDLParse.game)
        let saved = NBASchedule(season: "2026–27", games: games)
        let observed = Date().addingTimeInterval(-3600)
        let hold = BDLRefreshHold()
        let task = Task {
            await section.load(initialSnapshot: { .init(date: observed, value: saved) }) {
                await hold.wait()
                throw BDLError.rateLimit
            }
        }
        await hold.waitUntilEntered()
        #expect(section.loading && section.savedSnapshot && !section.isFresh)
        #expect(section.value?.games.filter(\.isFinal).count == 10)
        #expect(section.value?.games.filter { !$0.completed }.count == 70)
        #expect(section.updated == observed)
        await hold.release()
        #expect(!(await task.value))
        #expect(section.value?.games.count == 80 && section.updated == observed)
    }
    @Test @MainActor func savedLeagueRestoresEveryScopeBeforeRefreshAndSurvivesFailure() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let team = try #require(NBATeam.all.first { $0.id == "16" })
        let other = try #require(NBATeam.all.first { $0.conference != team.conference })
        let observed = Date().addingTimeInterval(-7200)
        let feed = NBALeaders(season: "2026–27", categories: [
            NBALeaderCategory(id: "pointsPerGame", label: "Points", abbreviation: "PPG", leaders: [
                NBALeader(id: "bdl-test1", name: "Selected Player", teamID: team.id, display: "25.0", value: 25),
                NBALeader(id: "bdl-test2", name: "Other Player", teamID: other.id, display: "20.0", value: 20)
            ])
        ])
        let disk = NBASection<NBALeaders>(key: "bdl-v1-leaders-table-v2-league", directory: directory)
        #expect(await disk.load(observedAt: { observed }) { feed })
        let provider = BDLProvider(client: BDLClient(spacing: 0, directory: directory, credential: { nil }))
        // A newly selected team has no individual snapshot. Derive it from the league.
        let session = NBASession(team: team, provider: provider, leaderCacheDirectory: directory)
        await session.restoreBDLLeaders(provider: provider)
        #expect(session.leagueLeaders.value?.categories[0].leaders.count == 2)
        #expect(session.teamLeaders.value?.categories[0].leaders.map(\.teamID) == [team.id])
        #expect(session.conferenceLeaders.value?.categories[0].leaders.map(\.teamID) == [team.id])
        #expect(session.teamLeaders.savedSnapshot && session.teamLeaders.updated == observed)
        #expect(!(await session.load("leaders")))
        #expect(!(await session.load("conference-leaders")))
        for section in [session.teamLeaders, session.leagueLeaders, session.conferenceLeaders] {
            #expect(section.value != nil && section.updated == observed && section.savedSnapshot)
            #expect(section.error?.contains("key") == true && !section.loading)
        }
    }
    @Test func completeRawLeaderCacheCanRestoreWithoutNetworkOrCredentials() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-7200)
        let routes = [
            "/nba/v1/season_averages/general?season=\(BDLParse.season())&season_type=regular&type=base&per_page=100",
            "/nba/v1/players/active?per_page=100"
        ]
        let bodies = [
            #"{"data":[{"player":{"id":1,"first_name":"Saved","last_name":"Player"},"stats":{"team_count":1,"pts":20.1}}],"meta":{}}"#,
            #"{"data":[{"id":1,"team":{"id":2}}],"meta":{}}"#
        ]
        for (route, body) in zip(routes, bodies) {
            let hash = SHA256.hash(data: Data(route.utf8)).map { String(format: "%02x", $0) }.joined()
            let cache = NBAFileCache(name: "nba-bdl-raw-\(hash).json", directory: directory)
            await cache.write(try JSONEncoder().encode(BDLReceipt(data: Data(body.utf8), date: observed)))
        }
        let provider = BDLProvider(client: BDLClient(directory: directory, credential: { nil }))
        let saved = try #require(try await provider.cachedLeaders())
        #expect(saved.date == observed)
        #expect(saved.value.categories.first?.leaders.first?.name == "Saved Player")
        #expect(await provider.observedAt("leaders") == nil) // Restoration isn't a successful refresh.
    }
    @Test @MainActor func restoredLeadersRemainVisibleWhileRefreshIsHeld() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-7200)
        let original = NBASection<[String]>(key: "saved-leaders", directory: directory)
        #expect(await original.load(observedAt: { observed }) { ["Saved player"] })
        let reopened = NBASection<[String]>(key: "saved-leaders", directory: directory)
        await reopened.restore()
        let hold = BDLRefreshHold()
        let task = Task { await reopened.load { await hold.wait(); throw BDLError.rateLimit } }
        await hold.waitUntilEntered()
        #expect(reopened.loading && reopened.value == ["Saved player"] && reopened.savedSnapshot)
        #expect(reopened.updated == observed && !reopened.isFresh)
        await hold.release()
        #expect(!(await task.value))
        #expect(reopened.value == ["Saved player"] && reopened.error?.contains("last saved") == true)
    }
    @Test func stableTeamIDsAndCompletedGameAreMapped() throws {
        #expect(BDLParse.teamIDs.count == 30)
        #expect(Set(BDLParse.teamIDs.values) == Set(NBATeam.all.map(\.id)))
        let game = try BDLParse.game(fixture("box")["data"].array[0])
        #expect(game.id == "bdl-21718063")
        #expect(game.away.teamID == "2" && game.home.teamID == "15")
        #expect(game.away.score == 117 && game.home.score == 97 && game.isFinal)
        #expect(game.away.quarters == [25, 33, 33, 26])
        let standings = try BDLParse.standings(fixture("standings")["data"].array)
        #expect(standings.count == 30)
        #expect(standings.first { $0.id == "2" }?.wins == 8)
        #expect(standings.first { $0.id == "2" }?.losses == 2)
    }
    @Test func streaksRequireCompleteMatchingRecordsAndIgnoreUpcomingGames() throws {
        let standings = try BDLParse.standings(fixture("standings")["data"].array)
        let games = try fixture("schedule")["data"].array.map(BDLParse.game)
        let boston = try #require(BDLParse.withStreaks(standings, games: games).first { $0.id == "2" })
        let finals = games.filter(\.isFinal).sorted { $0.date > $1.date }
        let won = try #require(finals.first?.won("2"))
        #expect(boston.streak == "\(won ? "W" : "L")\(finals.prefix { $0.won("2") == won }.count)")
        #expect(BDLParse.withStreaks(standings, games: Array(finals.dropFirst())).first { $0.id == "2" }?.streak == "—")
        #expect(BDLParse.withStreaks(standings, games: games + games).first { $0.id == "2" }?.streak == boston.streak)
    }
    @Test func scheduledGamesDoNotBecomeZeroScoreResults() throws {
        let games = try fixture("schedule")["data"].array.map(BDLParse.game)
        #expect(games.count == 80 && games.filter(\.isFinal).count == 10)
        #expect(games.filter { !$0.isFinal && !$0.isLive }.allSatisfy { $0.home.score == nil && $0.away.score == nil && $0.home.quarters.isEmpty })
        #expect(BDLParse.season(NBAParse.date("2027-02-01T01:00:00Z")!) == 2026)
    }
    @Test func liveNBAGamesIncludeQuarterAndTimeLeft() throws {
        let row = try NBAParse.json(Data(#"""
        {
          "id": 990001,
          "datetime": "2026-12-08T00:30:00.000Z",
          "status": "2nd Qtr",
          "status_state": "in_progress",
          "period": 2,
          "time": "04:12",
          "postponed": false,
          "home_team_score": 54,
          "visitor_team_score": 61,
          "home_q1": 28,
          "home_q2": 26,
          "visitor_q1": 31,
          "visitor_q2": 30,
          "home_team": {"id": 20, "abbreviation": "NYK", "full_name": "New York Knicks"},
          "visitor_team": {"id": 2, "abbreviation": "BOS", "full_name": "Boston Celtics"}
        }
        """#.utf8))
        let game = try BDLParse.game(row)
        #expect(game.isLive && !game.completed)
        #expect(game.home.score == 54 && game.away.score == 61)
        #expect(game.status == "Q2 4:12")
        #expect(game.away.quarters == [31, 30] && game.home.quarters == [28, 26])

        #expect(BDLParse.liveStatus(period: 4, time: "00:45", status: "4th Qtr") == "Q4 0:45")
        #expect(BDLParse.liveStatus(period: 4, time: "4.2", status: "4th Qtr") == "Q4 4.2")
        #expect(BDLParse.liveStatus(period: 5, time: "02:15", status: "OT") == "OT 2:15")
        #expect(BDLParse.liveStatus(period: 6, time: "1:08", status: "2OT") == "2OT 1:08")
        #expect(BDLParse.liveStatus(period: 3, time: "Q3 08:20", status: "3rd Qtr") == "Q3 8:20")
        #expect(BDLParse.liveStatus(period: 2, time: "2nd Qtr 04:12", status: "2nd Qtr") == "Q2 4:12")
        #expect(BDLParse.liveStatus(period: 0, time: "4:12 - 2nd", status: "") == "Q2 4:12")
        #expect(BDLParse.liveStatus(period: 2, time: "Halftime", status: "Halftime") == "Halftime")
        #expect(BDLParse.liveStatus(period: 2, time: "", status: "Halftime") == "Halftime")
        #expect(BDLParse.liveStatus(period: 2, time: "0:00", status: "Halftime") == "Halftime")
        #expect(BDLParse.liveStatus(period: 1, time: "End of 1st", status: "1st Qtr") == "End Q1")
        #expect(BDLParse.liveStatus(period: 3, time: "   ", status: "3rd Qtr") == "Q3")
        #expect(BDLParse.liveStatus(period: 0, time: "", status: "") == "Live")
    }
    @Test func boxDoesNotInventDNPOrStarterStatus() throws {
        let row = try fixture("box")["data"].array[0], lineups = try fixture("lineups")["data"].array
        let box = try BDLParse.box(row, lineups: lineups)
        #expect(box.teams.flatMap(\.players).filter(\.starter).count == 10)
        let levert = try #require(box.teams.flatMap(\.players).first { $0.name == "Caris LeVert" })
        #expect(levert.participationKnown == false && !levert.didNotPlay)
        let unknown = try BDLParse.box(row, lineups: [])
        #expect(unknown.teams.flatMap(\.players).allSatisfy { $0.participationKnown == false })
        #expect(box.teams.allSatisfy { $0.stats.isEmpty })
    }
    @Test func averagesNormalizePercentagesAndNeverPretendToBeTotals() throws {
        let averages = try NBAParse.json(Data(#"{"data":[{"player":{"id":1,"first_name":"Test","last_name":"Player"},"stats":{"team_count":1,"gp":14,"min":33.6,"pts":20.1,"fg3m":2.3,"fg_pct":0.425,"stl":0}},{"player":{"id":2,"first_name":"Traded","last_name":"Player"},"stats":{"team_count":2,"pts":30}}]}"#.utf8))["data"].array
        let players = try NBAParse.json(Data(#"{"data":[{"id":1,"team":{"id":2}},{"id":2,"team":{"id":2}}]}"#.utf8))["data"].array
        let feed = try BDLParse.leaders(averages, players: players, season: 2026)
        #expect(feed.categories.first { $0.id == "gamesPlayed" }?.leaders.first?.display == "14")
        #expect(feed.categories.first { $0.id == "avgMinutes" }?.leaders.first?.display == "33.6")
        #expect(feed.categories.first { $0.id == "fieldGoalPct" }?.leaders.first?.value == 42.5)
        #expect(feed.categories.first { $0.id == "threePointersPerGame" }?.leaders.first?.value == 2.3)
        #expect(!feed.categories.contains { $0.id == "threePointFieldGoalsMade" })
        #expect(feed.categories.first { $0.id == "stealsPerGame" }?.leaders.first?.value == 0)
        #expect(feed.categories.first { $0.id == "blocksPerGame" }?.leaders.isEmpty == true)
        #expect(feed.categories.flatMap(\.leaders).allSatisfy { $0.id != "bdl-2" })
    }
    @Test func cachesCoalescesPacesAndForcesRequestsWithoutLiveCalls() async throws {
        BDLStub.reset()
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [BDLStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = BDLClient(api: APIClient(session: session), spacing: 0.05, directory: directory, credential: { "test-key" })
        async let a = client.request("/nba/v1/teams", ttl: 300, force: false)
        async let b = client.request("/nba/v1/teams", ttl: 300, force: false)
        let (first, second) = try await (a, b)
        #expect(BDLStub.requests.count == 1 && first.date == second.date)
        let cached = try await client.request("/nba/v1/teams", ttl: 300, force: false)
        #expect(cached.date == first.date && BDLStub.requests.count == 1)
        _ = try await client.request("/nba/v1/teams", ttl: 300, force: true)
        #expect(BDLStub.requests.count == 2)
        #expect(BDLStub.requests[1].1.timeIntervalSince(BDLStub.requests[0].1) >= 0.04)
        #expect(BDLStub.requests.allSatisfy { $0.0.value(forHTTPHeaderField: "Authorization") == "test-key" && $0.0.url?.host == "api.balldontlie.io" })
        let reopened = BDLClient(api: APIClient(session: session), spacing: 0, directory: directory, credential: { "test-key" })
        _ = try await reopened.request("/nba/v1/teams", ttl: 300, force: false)
        #expect(BDLStub.requests.count == 2)
    }
    @Test func paginationIsCompleteAndMissingCredentialsNeverReachNetwork() async throws {
        BDLStub.reset(paginate: true)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [BDLStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let client = BDLClient(api: APIClient(session: session), spacing: 0, directory: dir, credential: { "test-key" })
        let feed = try await client.pages("/nba/v1/players/active?per_page=100", ttl: 60, force: false)
        #expect(feed.rows.count == 2 && BDLStub.requests.count == 2)
        let missing = BDLClient(api: APIClient(session: session), spacing: 0, directory: dir, credential: { nil })
        do { _ = try await missing.request("/nba/v1/teams", ttl: 60, force: false); Issue.record("Missing key accepted") }
        catch { #expect(error is BDLError) }
        #expect(BDLStub.requests.count == 2)
    }
    @Test @MainActor func cachedDataRetainsItsObservedTimeAndFailure() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let section = NBASection<[String]>(key: "bdl-test", directory: dir)
        let old = Date().addingTimeInterval(-3600)
        #expect(await section.load(observedAt: { old }) { ["saved"] })
        #expect(section.updated == old && !section.isFresh)
        #expect(!(await section.load { throw BDLError.unauthorized }))
        #expect(section.value == ["saved"] && section.updated == old)
        #expect(section.error?.contains("expired") == true)
    }
}
private final class BDLFixtureToken: NSObject {}
private final class BDLStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [(URLRequest, Date)] = []
    nonisolated(unsafe) private static var paginate = false
    static var requests: [(URLRequest, Date)] { lock.withLock { seen } }
    static func reset(paginate: Bool = false) { lock.withLock { seen = []; Self.paginate = paginate } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let paginate = Self.lock.withLock { Self.seen.append((request, Date())); return Self.paginate }
        let body = paginate && !(request.url?.query?.contains("cursor=") ?? false)
            ? #"{"data":[{"id":1}],"meta":{"next_cursor":2}}"# : #"{"data":[{"id":2}],"meta":{}}"#
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
}

private actor BDLOrderProbe {
    var values: [String] = []
    func append(_ value: String) { values.append(value) }
}
private actor BDLRefreshHold {
    private var held: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?
    private var entered = false
    func wait() async {
        entered = true
        observer?.resume(); observer = nil
        await withCheckedContinuation { held = $0 }
    }
    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { observer = $0 }
    }
    func release() { held?.resume(); held = nil }
}
