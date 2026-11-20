import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct BDLMLBTests {
    private func json(_ value: Any) throws -> NBAJSON { try NBAParse.json(JSONSerialization.data(withJSONObject: value)) }
    private func object(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: MLBFixtureToken.self).url(forResource: "bdl-mlb-" + name, withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    private func fixture(_ name: String) throws -> NBAJSON { try json(object(name)) }
    private func client(_ directory: URL) -> BDLClient {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MLBStub.self]
        return BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0, directory: directory, credential: { "fixture" })
    }
    private func player(_ id: Int, team: Int = 4) -> [String: Any] {
        ["id": id, "full_name": "Player \(id)", "position": "SS", "team": ["id": team]]
    }
    private func line(_ year: Int, id: Int = 7, postseason: Bool = false, values: [String: Any] = [:]) -> [String: Any] {
        ["player": player(id), "season": year, "postseason": postseason, "season_type": postseason ? "postseason" : "regular", "team_name": "Red Sox"].merging(values) { _, new in new }
    }
    @Test func all30IdentitiesDivisionsAndBiographies() throws {
        let teams = try fixture("teams")["data"].array.map(BDLMLBParse.team)
        #expect(Set(teams.map(\.id)) == Set(LabSport.mlb.teams.map(\.id)))
        #expect(try BDLMLBParse.providerID("2") == 4)
        #expect(try BDLMLBParse.providerID("10") == 19)
        for conference in ["AL", "NL"] {
            for division in ["East", "Central", "West"] { #expect(teams.filter { $0.conference == conference && $0.division == division }.count == 5) }
        }
        #expect(teams.allSatisfy { MLBNewsProvider.site($0) != nil })
        var row = player(1); row.merge(["jersey": "0", "draft": "2011: Rd 1, Pk 45 (COL)", "birth_place": "Irving, TX", "dob": "1992-11-15", "bats_throws": "R/R"]) { _, new in new }
        let parsed = try MLBPlayer(json(row))
        #expect(parsed.jersey == "0" && parsed.facts["Draft"] == "2011: Rd 1, Pk 45 (COL)")
        #expect(parsed.facts["Birthplace"] == "Irving, TX" && parsed.facts["Bats / Throws"] == "R/R")
        #expect(try MLBPlayer(json(player(2))).biography.isEmpty)
        #expect(BDLMLBParse.season(now: try #require(NBAParse.date("2027-01-03T12:00:00Z"))) == 2026)
        #expect(BDLMLBParse.season(now: try #require(NBAParse.date("2027-03-03T12:00:00Z"))) == 2027)
    }
    @Test func inningsAndRatesUseExactDenominatorsAndMissingStaysUnknown() throws {
        let a = MLBSeasonLine(try json(["pitching_ip": 1.2, "pitching_er": 1, "pitching_h": 2, "pitching_bb": 1, "pitching_k": 3,
                                      "batting_ab": 10, "batting_h": 3, "batting_tb": 5, "batting_obp": 0.4, "batting_hr": 0]))
        let b = MLBSeasonLine(try json(["pitching_ip": 0.2, "pitching_er": 1, "pitching_h": 1, "pitching_bb": 0, "pitching_k": 2,
                                      "batting_ab": 30, "batting_h": 6, "batting_tb": 12, "batting_obp": 0.2, "batting_hr": 1]))
        let total = try #require(MLBSeasonLine.total([a, b]))
        #expect(total.value(.innings) == 2.1)
        #expect(total.display(.era) == "7.71" && total.display(.whip) == "1.71")
        #expect(total.display(.average) == ".225" && total.display(.slugging) == ".425")
        #expect(total.value(.obp) == nil && total.value(.ops) == nil)
        #expect(total.value(.homeRuns) == 1 && a.display(.homeRuns) == "0")
        #expect(total.value(.runs) == nil && total.display(.runs) == "—")
        #expect(MLBSeasonLine.outs(6.2) == 20 && MLBSeasonLine.outs(6.3) == nil)
        #expect(MLBSeasonLine.outs(-1) == nil)
        let battingOnly = MLBSeasonLine(try json(["batting_ab": 1]))
        #expect(MLBSeasonLine.total([a, battingOnly])?.value(.innings) == 1.2)
        let partialPitching = MLBSeasonLine(try json(["pitching_gp": 1]))
        #expect(MLBSeasonLine.total([a, partialPitching])?.value(.innings) == nil)
        #expect(MLBPlayerStat.average.display(0) == ".000")
    }
    @Test func scheduleLifecycleExtraInningsAndMissingInnings() throws {
        var row = try #require(object("game")["data"] as? [String: Any])
        let game = try BDLMLBParse.game(json(row))
        #expect(game.isFinal && game.id == "bdl-mlb-5060183" && game.home.teamID == "2")
        #expect(game.home.quarters.count == 9 && game.home.score == 2)
        row["period"] = 11
        #expect(try BDLMLBParse.game(json(row)).status == "Final / 11")
        for state in ["scheduled", "postponed", "canceled", "delayed", "suspended", "abandoned", "unknown"] {
            row["status_state"] = state
            let parsed = try BDLMLBParse.game(json(row))
            #expect(!parsed.isFinal && !parsed.isLive)
            #expect(parsed.completed == ["canceled", "abandoned"].contains(state))
        }
        row["status_state"] = "in_progress"
        #expect(try BDLMLBParse.game(json(row)).isLive)
        row["status_state"] = "final"
        row["home_team_data"] = ["runs": 3, "inning_scores": [1, NSNull(), 2]]
        #expect(try BDLMLBParse.game(json(row)).home.quarters == [1, -1, 2])
        row["home_team_data"] = ["inning_scores": []]
        #expect(throws: BDLError.self) { try BDLMLBParse.game(json(row)) }
    }
    @Test func standingsAllDivisionsRecordsAndMissingTeams() throws {
        let rows = try fixture("standings")["data"].array, result = try BDLMLBParse.standings(rows, season: 2026)
        #expect(result.count == 30)
        for league in ["AL", "NL"] {
            #expect(LabStandingsDivision.groups(result, sport: .mlb, conference: league).allSatisfy { $0.rows.count == 5 })
        }
        #expect(result.first { $0.id == "2" }?.wins == rows.first { $0["team"]["id"].string == "4" }?["wins"].number.map(Int.init))
        #expect(throws: BDLError.self) { try BDLMLBParse.standings(Array(rows.dropLast()), season: 2026) }
        #expect(throws: BDLError.self) { try BDLMLBParse.standings(rows, season: 2025) }
    }
    @Test func tradedPlayerLabelsNullZeroesAndHomeMembership() throws {
        let rows = try fixture("season")["data"].array
        let feed = try BDLMLBParse.leaders(rows, teamID: "2", season: 2026)
        #expect(feed.categories.count == MLBPlayerStat.allCases.count)
        #expect(feed.categories.flatMap(\.leaders).allSatisfy { $0.teamID == "2" })
        // Eaton's current biography says Athletics; this season row still says Red Sox.
        #expect(feed.categories.first { $0.id == MLBPlayerStat.hits.rawValue }?.leaders.contains { $0.id == "bdl-mlb-5864" } == true)
        let custom = try BDLMLBParse.leaders([
            json(line(2026, id: 1, values: ["batting_gp": 1, "batting_h": 0])),
            json(line(2026, id: 2, values: ["pitching_gp": 1, "pitching_k": 0])),
            json(line(2026, id: 3, values: ["batting_gp": 1])),
            json(line(2026, id: 4, values: ["batting_h": 2, "pitching_ip": 1.2]))], teamID: "2", season: 2026)
        for ascending in [false, true] {
            for stat in MLBPlayerGroup.batting.columns {
                #expect(Set(LabLeaderTable.homeRows(custom, sport: .mlb, sort: stat.rawValue, ascending: ascending).map(\.athleteID)) == ["bdl-mlb-1", "bdl-mlb-4"])
            }
        }
        #expect(Set(LabLeaderTable.homeRows(custom, sport: .mlb, sort: "name", ascending: true, side: .defense).map(\.athleteID)) == ["bdl-mlb-2", "bdl-mlb-4"])
        #expect(throws: BDLError.self) { try BDLMLBParse.leaders(rows, teamID: "10", season: 2026) }
    }
    @Test func nativeBoxUsesGameTeamNotCurrentPlayerTeam() throws {
        let detail = try fixture("game")["data"], rows = try fixture("box")["data"].array
        let game = try BDLMLBParse.game(detail)
        let box = try BDLMLBParse.box(game, rows: rows, detail: detail)
        #expect(box.teams.count == 2 && box.teams.allSatisfy { !$0.players.isEmpty })
        #expect(box.teams.flatMap(\.players).contains { $0.stats["pitch-IP"] != nil })
        #expect(box.teams.flatMap(\.players).contains { $0.stats["bat-AB"] != nil })
        #expect(box.teams.flatMap(\.players).allSatisfy { !$0.didNotPlay && $0.participationKnown == false })
        #expect(box.teams.first { $0.id == "2" }?.stats.first { $0.id == "runs" }?.value == 2)
        #expect(throws: BDLError.self) { try BDLMLBParse.box(game, rows: [json(["game_id": 1])], detail: detail) }
    }
    @Test @MainActor func paginatedRosterForceFailureAndSportIsolation() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = client(directory), provider = MLBPlayers(client: client, directory: directory, season: 2004)
        let roster = try MLBPlayers.rosterRoute("2"), stats = try await provider.statsRoute(season: 2004)
        MLBStub.reset([roster: ["data": [player(7)], "meta": ["next_cursor": 7]], roster + "&cursor=7": ["data": [player(8)]], stats: ["data": [line(2004, values: ["batting_h": 0])]]])
        #expect(try await provider.roster(team: "2", force: false).players.count == 2)
        #expect(try await provider.stats(team: "2", force: false).stats[7]?.value(.hits) == 0)
        #expect(try await provider.cachedRoster(team: "2")?.players.count == 2)
        #expect(try await provider.cachedRoster(team: "10") == nil)
        _ = try await provider.roster(team: "2", force: true)
        #expect(MLBStub.requests.count == 5)
        let session = NBASession(team: LabSport.mlb.defaultTeam, provider: BDLMLBProvider(client: client, season: 2004, directory: directory), mlbPlayerProvider: provider)
        #expect(await session.load("players")); #expect(await session.load("player-stats"))
        MLBStub.reset([:], status: 503)
        #expect(await session.load("players", force: true) == false)
        #expect(session.mlbRoster.value?.count == 2 && session.mlbRoster.error != nil && session.mlbRosterStats.value?[7]?.value(.hits) == 0)
        MLBStub.reset([roster: ["data": [], "meta": ["next_cursor": 7]], roster + "&cursor=7": ["data": [], "meta": ["next_cursor": 7]]])
        await #expect(throws: BDLError.self) { try await provider.roster(team: "2", force: true) }
    }
    @Test func historyResumesAndWithholdsPartialCareerTotals() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = MLBPlayers(client: client(directory), directory: directory, season: 2004)
        let newest = try await provider.statsRoute(player: 7, season: 2004), middle = try await provider.statsRoute(player: 7, season: 2003), oldest = try await provider.statsRoute(player: 7, season: 2002)
        MLBStub.reset([newest: ["data": [line(2004, values: ["batting_h": 10])]]])
        let probe = MLBHistoryProbe()
        await #expect(throws: (any Error).self) { try await provider.career(7, phase: .regular, force: false) { await probe.add($0) } }
        #expect(await provider.saved(7, phase: .regular) == nil)
        #expect(await probe.values.allSatisfy { !$0.complete && $0.total == nil })
        MLBStub.reset([middle: ["data": [line(2003, values: ["batting_h": 5])]], oldest: ["data": []]])
        let complete = try await provider.career(7, phase: .regular, force: false) { _ in }
        #expect(complete.complete && complete.total?.value(.hits) == 15)
        #expect(!MLBStub.requests.contains(newest))
        var routes: [String: [String: Any]] = [:]
        for year in 2002...2004 { routes[try await provider.statsRoute(player: 7, season: year, phase: .playoffs)] = ["data": year == 2004 ? [line(year, postseason: true, values: ["batting_h": 2])] : []] }
        MLBStub.reset(routes)
        #expect(try await provider.career(7, phase: .playoffs, force: false) { _ in }.total?.value(.hits) == 2)
        MLBStub.reset([:], status: 503)
        await #expect(throws: (any Error).self) { try await provider.career(7, phase: .regular, force: true) { _ in } }
        #expect(await provider.saved(7, phase: .regular)?.total?.value(.hits) == 15)
    }
    @Test func officialRSSPreservesHeadlinesAndRejectsForeignLinks() throws {
        let rss = "<rss><channel><item><title><![CDATA[Red Sox & baseball: original title]]></title><link>https://www.mlb.com/redsox/news/test</link><pubDate>Wed, 11 Nov 2026 12:00:00 GMT</pubDate></item><item><title>Foreign</title><link>https://example.com/news</link><pubDate>Wed, 11 Nov 2026 12:00:00 GMT</pubDate></item></channel></rss>"
        let items = try MLBNewsProvider.parse(Data(rss.utf8), team: LabSport.mlb.defaultTeam)
        #expect(items.count == 1 && items[0].headline == "Red Sox & baseball: original title")
        #expect(throws: BDLError.self) { try MLBNewsProvider.parse(Data("<html/>".utf8), team: LabSport.mlb.defaultTeam) }
    }
    @Test @MainActor func completeLeagueSnapshotsSurviveFailedForceRefresh() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = client(directory), provider = BDLMLBProvider(client: client, season: 2004, directory: directory)
        let route = "/mlb/v1/season_stats?season=2004&season_type=regular&per_page=100"
        let first = line(2004, values: ["batting_h": 5])
        var foreign = line(2004, id: 8, values: ["batting_h": 7]); foreign["team_name"] = "Giants"
        MLBStub.reset([route: ["data": [first], "meta": ["next_cursor": 7]], route + "&cursor=7": ["data": [foreign]]])
        let feed = try await provider.leaders(team: "2", force: false)
        #expect(feed.categories.first { $0.id == "batting_h" }?.leaders.count == 1)
        #expect(try await provider.leaders(team: "26", force: false).categories.first { $0.id == "batting_h" }?.leaders.first?.name == "Player 8")
        #expect(MLBStub.requests.count == 2)
        let section = NBASection<NBALeaders>(key: "mlb-leader-failure", directory: directory)
        #expect(await section.load { feed })
        MLBStub.reset([:], status: 503)
        #expect(await section.load { try await provider.leaders(team: "2", force: true) } == false)
        #expect(section.value?.categories.first { $0.id == "batting_h" }?.leaders.first?.value == 5)
        #expect(await provider.cachedLeaders(team: "2")?.value.categories.first { $0.id == "batting_h" }?.leaders.first?.value == 5)
        #expect(MLBStub.requests == [route])
        MLBStub.reset([route: ["data": [line(2004, values: ["batting_h": 9])]]])
        #expect(try await provider.leaders(team: "2", force: true).categories.first { $0.id == "batting_h" }?.leaders.first?.value == 9)
        // Unknown season labels fail validation before replacing any team cache.
        var bad = first; bad["team_name"] = "Unknown club"
        MLBStub.reset([route: ["data": [bad]]])
        await #expect(throws: BDLError.self) { try await provider.leaders(team: "2", force: true) }
        #expect(await provider.cachedLeaders(team: "2")?.value.categories.first { $0.id == "batting_h" }?.leaders.first?.value == 9)
    }
    @Test func localDatesKeepDoubleheadersAndScheduleExcludesSpring() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let provider = BDLMLBProvider(client: client(directory), season: 2026, directory: directory, calendar: calendar)
        var early = try #require(object("game")["data"] as? [String: Any])
        early["id"] = 100; early["date"] = "2026-09-28T01:00:00Z"
        var second = early; second["id"] = 101; second["date"] = "2026-09-28T04:00:00Z"
        var tomorrow = early; tomorrow["id"] = 102; tomorrow["date"] = "2026-09-28T19:00:00Z"
        let firstRoute = "/mlb/v1/games?dates[]=2026-09-27&per_page=100", nextRoute = "/mlb/v1/games?dates[]=2026-09-28&per_page=100"
        MLBStub.reset([firstRoute: ["data": [early]], nextRoute: ["data": [early, second, tomorrow]]])
        let games = try await provider.scoreboard(on: #require(NBAParse.date("2026-09-27T19:00:00Z")), force: true)
        #expect(games.map(\.id) == ["bdl-mlb-100", "bdl-mlb-101"])
        var spring = early; spring["id"] = 103; spring["season_type"] = "spring_training"
        let route = "/mlb/v1/games?team_ids[]=4&seasons[]=2026&per_page=100"
        MLBStub.reset([route: ["data": [spring, early], "meta": ["next_cursor": 100]], route + "&cursor=100": ["data": [second]]])
        #expect(try await provider.schedule(team: "2", force: true).games.map(\.id) == ["bdl-mlb-100", "bdl-mlb-101"])
        #expect(try await provider.cachedSchedule(team: "2")?.value.games.count == 2)
        early["season"] = 2025
        MLBStub.reset([route: ["data": [early]]])
        await #expect(throws: BDLError.self) { try await provider.schedule(team: "2", force: true) }
    }
    @Test func mlbSocialReadsStaticFeedsAndPreservesOriginalPosts() throws {
        for team in LabSport.mlb.teams {
            let url = try MLBSocialSnapshotProvider.snapshotURL(team: team)
            #expect(url.path.hasSuffix("/data/mlb/\(team.abbreviation)/x-feed.json") && url.host == LabSocialTests.expectedHost)
        }
        let now = ISO8601DateFormatter().string(from: Date()), recent = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3600))
        let post: [String: Any] = ["id": "123", "text": "Original post", "author": "Red Sox", "handle": "RedSox", "url": "https://x.com/RedSox/status/123", "published": recent, "likes": 7]
        var value: [String: Any] = ["generated_at": now, "likes_as_of": now, "sport": "mlb", "team_id": "2", "source_kind": "syndication-lab", "source_url": "https://x.com/i/lists/1431748439818346496", "recent": [post], "popular": [post]]
        #if HUB_X_TEAM_LINKS
        // Public Hub Ball rejects prototype-only snapshots. Use an explicitly
        // licensed synthetic fixture to check permitted post preservation.
        #expect(throws: SocialFeedError.unsupportedSource) {
            try MLBSocialSnapshotProvider.parse(JSONSerialization.data(withJSONObject: value), team: LabSport.mlb.defaultTeam)
        }
        value["source_kind"] = "licensed"
        #endif
        let feed = try MLBSocialSnapshotProvider.parse(JSONSerialization.data(withJSONObject: value), team: LabSport.mlb.defaultTeam)
        #expect(feed.teamID == "2" && feed.sport == "mlb" && feed.likesAsOf == now)
        #expect(feed.posts(mode: .recent, team: "2").first?.text == "Original post")
        #expect(feed.posts(mode: .popular, team: "2").first?.likes == 7)
        #expect(feed.posts(mode: .recent, team: "10").isEmpty)
    }
    @Test func recordedAllTeamRoutesAndCareer() async throws {
        guard let path = ProcessInfo.processInfo.environment["HUB_MLB_FIXTURE_PATH"] else { return }
        let routes = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: path))) as? [String: [String: Any]])
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        MLBStub.reset(routes)
        let client = client(directory), provider = BDLMLBProvider(client: client, season: 2026, directory: directory), players = MLBPlayers(client: client, directory: directory, season: 2026)
        for team in LabSport.mlb.teams {
            let feed = try await provider.leaders(team: team.id, force: false)
            #expect(feed.categories.flatMap(\.leaders).allSatisfy { $0.teamID == team.id })
            #expect(try await players.roster(team: team.id, force: false).players.count > 20)
            _ = try await players.stats(team: team.id, force: false)
        }
        #expect(try await provider.standings(force: false).count == 30)
        let schedule = try await provider.schedule(team: "2", force: false)
        #expect(schedule.games.count >= 162 && Set(schedule.games.map(\.id)).count == schedule.games.count)
        #expect(try await provider.box(game: "bdl-mlb-5060183", force: false).teams.count == 2)
        let history = try await players.career(208, phase: .regular, force: false) { _ in }
        #expect(history.complete && history.total?.value(.homeRuns) != nil && history.total?.value(.innings) != nil)
        let playoffs = try await players.career(208, phase: .playoffs, force: false) { _ in }
        #expect(playoffs.complete)
        #expect(MLBStub.requests.allSatisfy { $0.hasPrefix("/mlb/v1/") })
    }
}
private final class MLBFixtureToken {}
private actor MLBHistoryProbe {
    var values: [MLBCareerSnapshot] = []
    func add(_ value: MLBCareerSnapshot) { values.append(value) }
}
private nonisolated final class MLBStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var routes: [String: [String: Any]] = [:]
    nonisolated(unsafe) static var requests: [String] = []
    nonisolated(unsafe) static var status = 200
    static func reset(_ routes: [String: [String: Any]], status: Int = 200) { self.routes = routes; requests = []; self.status = status }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, route = url.path + (url.query(percentEncoded: false).map { "?" + $0 } ?? "")
        Self.requests.append(route)
        let payload = Self.routes[route], code = Self.routes[route] == nil ? 503 : Self.status
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: payload ?? [:])) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
