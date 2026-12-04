import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct BDLNFLTests {
    private func data(_ name: String) throws -> Data {
        let url = try #require(Bundle(for: NFLFixtureToken.self).url(forResource: "bdl-nfl-" + name, withExtension: "json"))
        return try Data(contentsOf: url)
    }
    private func fixture(_ name: String) throws -> NBAJSON { try NBAParse.json(data(name)) }
    private func object(_ name: String) throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: data(name)) as? [String: Any]) }
    private func json(_ value: Any) throws -> NBAJSON { try NBAParse.json(JSONSerialization.data(withJSONObject: value)) }

    @Test func all32ProviderIdentitiesPreserveAppTeams() throws {
        let teams = try fixture("teams")["data"].array.map(BDLNFLParse.team)
        #expect(Set(teams.map(\.id)) == Set(LabSport.nfl.teams.map(\.id)))
        #expect(try BDLNFLParse.providerID("17") == 1)
        #expect(try BDLNFLParse.providerID("2") == 3)
        #expect(Set(BDLNFLParse.teamIDs.values).count == 32)
        for team in teams { #expect(NFLNewsProvider.site(team)?.host != nil) }
        #expect(BDLNFLParse.season(now: try #require(NBAParse.date("2027-02-10T12:00:00Z"))) == 2026)
        #expect(BDLNFLParse.season(now: try #require(NBAParse.date("2027-09-10T12:00:00Z"))) == 2027)
    }
    @Test @MainActor func patriotsFlexedKickoffAndFinalSurviveAnOlderScheduleRow() throws {
        let teams = try fixture("teams")["data"].array
        let chargers = try #require(teams.first { $0["name"].string == "Chargers" })
        var row = try #require((object("schedule")["data"] as? [[String: Any]])?.first)
        row["home_team"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(chargers))
        row["id"] = 1392393
        row["status_state"] = "scheduled"
        row["date"] = "2026-11-30T01:20:00Z"
        let original = try BDLNFLParse.game(json(row))
        row["date"] = "2026-11-29T21:05:00Z"
        let rescheduled = try BDLNFLParse.game(json(row))
        let clock = try #require(NBAParse.date("2026-11-29T20:50:00Z"))
        #expect(NBASession.homeUpcoming([rescheduled], now: clock).first?.date == clock.addingTimeInterval(15 * 60))
        row["status_state"] = "in_progress"
        let live = try BDLNFLParse.game(json(row))
        let merged = NBASession.mergeSchedule([original], scoreboard: [live], teamID: "17")
        #expect(merged.first?.date == rescheduled.date && merged.first?.isLive == true)
        row["status_state"] = "final"
        let final = try BDLNFLParse.game(json(row))
        for games in [NBASession.mergeSchedule([original], scoreboard: [final], teamID: "17"),
                      NBASession.mergeSchedule([final], scoreboard: [original], teamID: "17")] {
            #expect(games.count == 1 && games.first?.isFinal == true)
            #expect(NBASession.homeUpcoming(games, now: clock).isEmpty)
        }
    }

    @Test func lifecycleTiesOvertimeMissingPeriodsAndIdentity() throws {
        var game = try #require((object("schedule")["data"] as? [[String: Any]])?.first)
        let final = try BDLNFLParse.game(json(game))
        #expect(final.id == "bdl-nfl-1392216" && final.away.teamID == "17" && final.home.teamID == "26")
        #expect(final.isFinal && final.home.quarters == [0, 0, 3, 10])
        game["home_team_q2"] = NSNull(); game["home_team_ot"] = 3
        #expect(try BDLNFLParse.game(json(game)).home.quarters == [0, -1, 3, 10, 3])
        game["visitor_team_score"] = 13
        #expect(try BDLNFLParse.game(json(game)).won("17") == nil)
        for state in ["scheduled", "postponed", "canceled", "delayed", "suspended", "unknown", "abandoned"] {
            game["status_state"] = state
            let parsed = try BDLNFLParse.game(json(game))
            #expect(!parsed.isLive && !parsed.isFinal)
            #expect(parsed.completed == ["canceled", "abandoned"].contains(state))
        }
        game["status_state"] = "in_progress"
        #expect(try BDLNFLParse.game(json(game)).isLive)
        game["status_state"] = "final"; game["home_team_score"] = NSNull()
        #expect(throws: BDLError.self) { try BDLNFLParse.game(json(game)) }
        game["home_team"] = game["visitor_team"]
        #expect(throws: BDLError.self) { try BDLNFLParse.game(json(game)) }
    }
    @Test func standingsUseProviderSeedsAndTies() throws {
        let rows = try fixture("standings")["data"].array
        let result = try BDLNFLParse.standings(rows, season: 2026)
        #expect(result.count == 32)
        for conference in LabSport.nfl.conferences {
            #expect(result.filter { $0.conference == conference }.count == 16)
            #expect(LabStandingsDivision.groups(result, sport: .nfl, conference: conference).allSatisfy { $0.rows.count == 4 })
        }
        var wire = try #require(object("standings")["data"] as? [[String: Any]])
        wire[0]["wins"] = 3; wire[0]["losses"] = 2; wire[0]["ties"] = 1
        let modified = try BDLNFLParse.standings(json(wire).array, season: 2026)
        #expect(modified.first { $0.id == "20" }?.pct == "0.583")
        #expect(throws: BDLError.self) { try BDLNFLParse.standings(rows, season: 2025) }
        #expect(throws: BDLError.self) { try BDLNFLParse.standings(Array(rows.dropLast()), season: 2026) }
    }
    @Test func seasonTotalsPreserveNullZeroHalfSacksAndPassingVersusDefense() throws {
        let rows = try fixture("season")["data"].array
        let result = try BDLNFLParse.leaders(rows, teamID: "17", season: 2026, passesDefended: ["13880594": 0])
        #expect(result.categories.count == LabSport.nfl.allLeaderCategories.count)
        #expect(result.categories.flatMap(\.leaders).allSatisfy { $0.teamID == "17" })
        for (key, field) in BDLNFLParse.fields where key != "passesDefended" {
            let category = try #require(result.categories.first { $0.id == key })
            for row in rows {
                let player = category.leaders.first { $0.id == "bdl-nfl-" + row["player"]["id"].string }
                #expect(player?.value == row[field].number)
            }
        }
        let pd = try #require(result.categories.first { $0.id == "passesDefended" })
        #expect(pd.leaders.count == 1 && pd.leaders.first?.value == 0)
        var row = try #require((object("season")["data"] as? [[String: Any]])?.first)
        row["defensive_sacks"] = 1.5; row["passing_interceptions"] = 8; row["defensive_interceptions"] = 2
        let feed = try BDLNFLParse.leaders([json(row)], teamID: "17", season: 2026, passesDefended: [:])
        #expect(feed.categories.first { $0.id == "sacks" }?.leaders.first?.value == 1.5)
        #expect(feed.categories.first { $0.id == "interceptions" }?.leaders.first?.value == 2)
    }
    @Test func nativeBoxHasBothTeamsAndRejectsMismatchedGame() throws {
        let game = try BDLNFLParse.game(fixture("schedule")["data"].array[0])
        let rows = try fixture("game-stats")["data"].array
        let teamRows = try fixture("team-stats")["data"].array
        let box = try BDLNFLParse.box(game, rows: rows, teamStats: teamRows)
        #expect(Set(box.teams.map(\.id)) == ["17", "26"])
        #expect(box.teams.allSatisfy { !$0.players.isEmpty && !$0.stats.isEmpty })
        #expect(box.teams.flatMap(\.players).allSatisfy { $0.participationKnown == false })
        var wrong = try #require((object("game-stats")["data"] as? [[String: Any]])?.first)
        wrong["game"] = ["id": -1]
        #expect(throws: BDLError.self) { try BDLNFLParse.box(game, rows: [json(wrong)], teamStats: []) }
    }
    @MainActor @Test func homeBoxUsesOffensiveRolesAndVerifiedTeamTotals() throws {
        let game = try BDLNFLParse.game(fixture("schedule")["data"].array[0])
        let rows = try fixture("game-stats")["data"].array
        let teamRows = try fixture("team-stats")["data"].array
        let team = try #require(LabSport.nfl.team("17"))
        let box = try BDLNFLParse.box(game, rows: rows, teamStats: teamRows)
        let tables = LabLastGameTable.summary(game: game, box: box, team: team)
        let players = try #require(tables.first)
        #expect(players.columns == ["C/Att", "Pass Yd", "Rec", "Rec Yd", "Rush Yd", "TD", "INT"])
        #expect(players.rows.map(\.name) == ["Drake Maye", "Rhamondre Stevenson", "Mack Hollins", "A.J. Brown", "Hunter Henry"])
        #expect(players.rows.prefix(3).map(\.values) == [["23/33", "178", "", "", "47", "1", "3"], ["", "", "5", "44", "51", "0", ""],
                                               ["", "", "4", "51", "", "0", ""]])
        let teams = try #require(tables.last)
        let stats = Dictionary(uniqueKeysWithValues: zip(teams.columns, teams.rows[0].values))
        #expect(teams.columns == ["Yds", "Pass", "Rush", "1st", "TOP", "TO", "Pen/Yds"])
        #expect(stats["TOP"] == "34:17" && stats["Pen/Yds"] == "7/50" && stats["TO"] == "3")
        let incomplete = try BDLNFLParse.box(game, rows: rows.filter { $0["player"]["last_name"].string != "Stevenson" }, teamStats: teamRows)
        #expect(incomplete.teams.first { $0.id == team.id }?.stats.contains { $0.id == "offensive_touchdowns" } == false)
    }

    @Test func officialRSSPreservesHeadlinesAndRejectsForeignLinks() throws {
        let rss = """
        <rss><channel><item><title><![CDATA[Maye & Patriots: original headline]]></title><link>https://www.patriots.com/news/one</link><pubDate>Tue, 10 Nov 2026 12:00:00 GMT</pubDate></item><item><title>Wrong site</title><link>https://www.espn.com/story</link><pubDate>Tue, 10 Nov 2026 12:00:00 GMT</pubDate></item></channel></rss>
        """
        let items = try NFLNewsProvider.parse(Data(rss.utf8), team: LabSport.nfl.defaultTeam)
        #expect(items.count == 1 && items[0].headline == "Maye & Patriots: original headline")
        #expect(throws: BDLError.self) { try NFLNewsProvider.parse(Data("<html/>".utf8), team: LabSport.nfl.defaultTeam) }
    }
    @Test func leagueCalendarFetchesWholeWeekAndPreservesOfficialWeek() async throws {
        let template = try #require((object("schedule")["data"] as? [[String: Any]])?.first)
        let days = ["2026-11-26T20:00:00Z", "2026-11-29T20:00:00Z", "2026-11-30T20:00:00Z", "2026-12-03T20:00:00Z"]
        let rows = days.enumerated().map { index, date in
            var row = template
            row["id"] = index + 1; row["date"] = date; row["week"] = index == 3 ? 14 : 13
            row["postseason"] = false
            return row
        }
        let route = "/nfl/v1/games?seasons[]=2026&season_types[]=2&season_types[]=3&per_page=100"
        NFLStub.reset(routes: [route: ["data": rows]])
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [NFLStub.self]
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0, directory: directory, credential: { "fixture" })
        let provider = BDLNFLProvider(client: client, season: 2026, directory: directory)
        let date = try #require(NBAParse.date("2026-11-29T12:00:00Z"))
        let games = try await provider.leagueWeek(on: date, force: false)
        #expect(games.map(\.id) == ["bdl-nfl-1", "bdl-nfl-2", "bdl-nfl-3"])
        #expect(games.allSatisfy { $0.nflWeek == 13 && $0.nflSeasonType == 2 })
        #expect(NFLStub.requests.count == 1)
        _ = try await provider.leagueWeek(on: date, force: true)
        #expect(NFLStub.requests.count == 2)
    }

    @Test func providerCachesPaginationAndForceRefreshWithoutESPN() async throws {
        let games = try #require(object("schedule")["data"] as? [[String: Any]])
        let route = "/nfl/v1/games?team_ids[]=1&seasons[]=2026&season_types[]=2&season_types[]=3&per_page=100"
        NFLStub.reset(routes: [route: ["data": Array(games.prefix(1)), "meta": ["next_cursor": 99]], route + "&cursor=99": ["data": Array(games.dropFirst())]])
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [NFLStub.self]
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0, directory: directory, credential: { "fixture" })
        let provider = BDLNFLProvider(client: client, season: 2026, directory: directory)
        let first = try await provider.schedule(team: "17", force: false)
        #expect(first.games.count == games.count && NFLStub.requests.count == 2)
        _ = try await provider.schedule(team: "17", force: false)
        #expect(NFLStub.requests.count == 2)
        _ = try await provider.schedule(team: "17", force: true)
        #expect(NFLStub.requests.count == 4)
        #expect(try await provider.cachedSchedule(team: "17")?.value.games.count == games.count)
        #expect(NFLStub.requests.allSatisfy { $0.host == "api.balldontlie.io" && $0.path.hasPrefix("/nfl/v1/") })
        let section = await NBASection<NBASchedule>(key: "nfl-test", directory: directory)
        _ = await section.load { first }
        NFLStub.reset(routes: [:], status: 503)
        #expect(await section.load { try await provider.schedule(team: "17", force: true) } == false)
        #expect(await section.value?.games.count == games.count)
        #expect(await section.error != nil)
    }
    @Test func legacyLeadersRestoreButRefreshProjectsTheExpandedColumns() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = NBALeaders(season: "2026", categories: [NBALeaderCategory(id: "passingYards", label: "Passing yards", abbreviation: "PASS", leaders: [
            NBALeader(id: "bdl-nfl-7", name: "Saved Player", teamID: "17", display: "100", value: 100)
        ])])
        let value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old))
        let now = Date().timeIntervalSinceReferenceDate
        let cache = NBAFileCache(name: "nba-nfl-bdl-leaders-v2-2026-17.json", directory: directory)
        await cache.write(try JSONSerialization.data(withJSONObject: ["value": value, "date": now, "checkedAt": now]))
        let route = "/nfl/v1/season_stats?season=2026&team_id=1&season_types[]=2&per_page=100"
        NFLStub.reset(routes: [route: ["data": [], "meta": [:]]])
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [NFLStub.self]
        let provider = BDLNFLProvider(client: BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0,
                                                       directory: directory, credential: { "fixture" }), season: 2026, directory: directory)
        #expect(await provider.cachedLeaders(team: "17")?.value.categories.count == 1)
        #expect(await provider.cachedLeaders(team: "17", allowLegacy: false) == nil)
        let refreshed = try await provider.leaders(team: "17", force: false)
        #expect(refreshed.categories.count == LabSport.nfl.allLeaderCategories.count)
        #expect(refreshed.categories.contains { $0.id == "passingAttempts" })
        #expect(refreshed.categories.contains { $0.id == "fumblesRecovered" })
        #expect(NFLStub.requests.count == 1)
        #expect(await provider.cachedLeaders(team: "17", allowLegacy: false)?.value.categories.count == refreshed.categories.count)
        let sectionCache = NBAFileCache(name: "nba-nfl-bdl-v1-leaders-table-v2-17.json", directory: directory)
        await sectionCache.write(try JSONSerialization.data(withJSONObject: ["value": value, "date": now]))
        NFLStub.reset(routes: [:], status: 503)
        let owner = await NBASession(team: LabSport.nfl.defaultTeam, provider: provider, leaderCacheDirectory: directory)
        #expect(await owner.load("leaders", force: true) == false)
        #expect(await owner.teamLeaders.value?.categories.first?.leaders.first?.name == "Saved Player")
    }
    @Test func nflCannotFallBackToESPN() async {
        await #expect(throws: BDLError.self) { try await ESPNResearchProvider(sport: .nfl).scoreboard(force: true) }
        #expect(BDLRequestGate.priority("/nfl/v1/games?team_ids[]=1") > BDLRequestGate.priority("/nfl/v1/season_stats?season=2026"))
    }
    @Test func localCalendarDayFetchesBothUTCBucketsAndFiltersResults() async throws {
        let games = try #require(object("schedule")["data"] as? [[String: Any]])
        let game = games[0] // Sep 10 00:20 UTC is Sep 9 in New York.
        NFLStub.reset(routes: ["/nfl/v1/games?dates[]=2026-09-09&per_page=100": ["data": []],
                               "/nfl/v1/games?dates[]=2026-09-10&per_page=100": ["data": [game, games[1]]]])
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [NFLStub.self]
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0, directory: directory, credential: { "fixture" })
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let provider = BDLNFLProvider(client: client, season: 2026, directory: directory, calendar: calendar)
        let result = try await provider.scoreboard(on: #require(NBAParse.date("2026-09-09T12:00:00Z")), force: true)
        #expect(result.map(\.id) == ["bdl-nfl-1392216"])
        #expect(NFLStub.requests.count == 2)
    }
    @Test func recordedLiveProviderLoadsEveryTeamAndScope() async throws {
        guard let path = ProcessInfo.processInfo.environment["HUB_NFL_FIXTURE_PATH"] else { return }
        let routes = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        NFLStub.reset(routes: routes)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [NFLStub.self]
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0, directory: directory, credential: { "fixture" })
        let provider = BDLNFLProvider(client: client, season: 2026, directory: directory)
        let league = try await provider.leaders(team: nil, force: false)
        #expect(Set(league.categories.flatMap(\.leaders).map(\.teamID)).count == 32)
        for team in LabSport.nfl.teams {
            let feed = try await provider.leaders(team: team.id, force: false)
            #expect(feed.categories.allSatisfy { !$0.leaders.isEmpty })
            #expect(feed.categories.flatMap(\.leaders).allSatisfy { $0.teamID == team.id })
            let schedule = try await provider.schedule(team: team.id, force: false)
            let final = schedule.games.last { $0.isFinal }
            let game = try #require(final)
            let box = try await provider.box(game: game.id, force: false)
            #expect(box.teams.count == 2 && box.teams.allSatisfy { !$0.players.isEmpty && !$0.stats.isEmpty })
            #expect(try await provider.stats(team: team.id, force: false).count == 4)
        }
        let restored = BDLNFLProvider(client: client, season: 2026, directory: directory)
        #expect(await restored.cachedLeaders(team: "17") != nil)
        let count = NFLStub.requests.count
        _ = try await restored.leaders(team: "17", force: false)
        #expect(NFLStub.requests.count == count)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        #expect(files.filter { $0.pathExtension == "json" }.count <= 128)
        #expect(try files.reduce(0) { try $0 + ($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) } <= 8_388_608)
    }
    @Test func recordedLiveAllTeamResponsesUseNativeParsers() throws {
        guard let path = ProcessInfo.processInfo.environment["HUB_NFL_FIXTURE_PATH"] else { return }
        let routes = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        let standings = try json(try #require(routes["/nfl/v1/standings?season=2026"]))
        #expect(try BDLNFLParse.standings(standings["data"].array, season: 2026).count == 32)
        for team in LabSport.nfl.teams {
            let id = try BDLNFLParse.providerID(team.id)
            let scheduleKey = "/nfl/v1/games?team_ids[]=\(id)&seasons[]=2026&season_types[]=2&season_types[]=3&per_page=100"
            let games = try json(try #require(routes[scheduleKey]))["data"].array
            var pd: [String: Double] = [:]
            for row in games {
                let game = try BDLNFLParse.game(row)
                #expect(game.home.teamID == team.id || game.away.teamID == team.id)
                guard game.isFinal, !row["postseason"].bool else { continue }
                let stats = try json(try #require(routes["/nfl/v1/stats?game_ids[]=\(row["id"].string)&per_page=100"]))["data"].array
                for stat in stats where try BDLNFLParse.team(stat["team"]).id == team.id {
                    if let value = stat["passes_defended"].number { pd[stat["player"]["id"].string, default: 0] += value }
                }
            }
            let key = "/nfl/v1/season_stats?season=2026&team_id=\(id)&season_types[]=2&per_page=100"
            let feed = try BDLNFLParse.leaders(json(try #require(routes[key]))["data"].array, teamID: team.id, season: 2026, passesDefended: pd)
            #expect(feed.categories.allSatisfy { !$0.leaders.isEmpty }, "Missing category for \(team.abbreviation)")
        }
    }
}

private final class NFLFixtureToken: NSObject {}
private nonisolated final class NFLStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [String: Any] = [:]
    nonisolated(unsafe) private static var seen: [URL] = []
    nonisolated(unsafe) private static var status = 200
    static var requests: [URL] { lock.withLock { seen } }
    static func reset(routes: [String: Any], status: Int = 200) { lock.withLock { self.routes = routes; seen = []; self.status = status } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let (body, code): (Data, Int) = Self.lock.withLock {
            Self.seen.append(url)
            let key = url.path + (url.query.map { "?" + ($0.removingPercentEncoding ?? $0) } ?? "")
            return ((try? JSONSerialization.data(withJSONObject: Self.routes[key] ?? ["data": []])) ?? Data(), Self.status)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
