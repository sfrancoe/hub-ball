import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct BDLNHLTests {
    private func json(_ value: Any) throws -> NBAJSON { try NBAParse.json(JSONSerialization.data(withJSONObject: value)) }
    private func fixture() throws -> [String: [String: Any]] {
        let url = try #require(Bundle(for: NHLFixtureToken.self).url(forResource: "bdl-nhl-sample", withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [String: Any]])
    }
    private func client(_ directory: URL) -> BDLClient {
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [NHLStub.self]
        return BDLClient(api: APIClient(session: URLSession(configuration: c)), spacing: 0, directory: directory, credential: { "fixture" })
    }
    @Test func identitiesAndSeasonConvention() throws {
        #expect(LabSport.nhl.teams.count == 32 && Set(LabSport.nhl.teams.compactMap(\.bdlID)).count == 32)
        #expect(try BDLNHLParse.providerID("1") == 51)
        let roster = try json(fixture()["/nhl/v1/players?team_ids[]=51&seasons[]=2026&per_page=100"]!)["data"].array
        let player = try NHLPlayer(roster[0], season: 2026)
        #expect(player.teamIDs == ["1"] && player.facts["Height"] == "6′ 2″")
        #expect(player.facts["Birthplace"] != nil && player.facts["Draft"] == nil)
        #expect(BDLNHLParse.seasonLabel(2026) == "2026–27")
        #expect(BDLNHLParse.season(now: try #require(NBAParse.date("2027-04-03T12:00:00Z"))) == 2026)
        #expect(BDLNHLParse.season(now: try #require(NBAParse.date("2027-10-03T12:00:00Z"))) == 2027)
    }
    @Test func timePercentagesAndCareerDenominators() throws {
        #expect(NHLPlayerStat.icePerGame.display(1422.895) == "23:43")
        #expect(NHLPlayerStat.ice.display(47302) == "788:22")
        #expect(NHLPlayerStat.savePct.display(0.91988) == ".920")
        #expect(NHLPlayerStat.faceoff.display(0.48205) == "48.2")
        #expect(NHLPlayerStat.plusMinus.display(-12) == "-12")
        let a = NHLSeasonLine(values: ["saves": 18, "shots_against":20, "goals_against":2, "time_on_ice":1800, "goalie_games_played":1])
        let b = NHLSeasonLine(values: ["saves": 57, "shots_against":60, "goals_against":3, "time_on_ice":7200, "goalie_games_played":2])
        let total = try #require(NHLSeasonLine.total([a,b]))
        #expect(total.display(.savePct) == ".938" && total.display(.gaa) == "2.00")
        #expect(total.display(.ice) == "150:00" && total.value(.goalieGames) == 3)
        #expect(total.value(.faceoff) == nil && total.value(.icePerGame) == nil)
        #expect(NHLSeasonLine.total([a,NHLSeasonLine(values:["goalie_games_played":1])])?.value(.saves) == nil)
        let skater = try NHLSeasonLine(json([["name":"goals","value":0], ["name":"games_played","value":1]]).array, goalie: false)
        #expect(skater.value(.goals) == 0 && skater.value(.goalieGames) == nil)
        #expect(throws: BDLError.self) { try NHLSeasonLine(json([["name":"goals","value":0], ["name":"goals","value":1]]).array, goalie: false) }
    }
    @Test func gamesPeriodsShootoutsAndNativeBox() throws {
        let r = try fixture(), route = "/nhl/v1/games?game_ids[]=3328325&per_page=100"
        var row = try #require((r[route]!["data"] as? [[String:Any]])?.first)
        let periods = try json(r["/nhl/v1/team_period_stats?game_ids[]=3328325&per_page=100"]!)["data"].array
        let game = try BDLNHLParse.game(json(row), periods: periods)
        #expect(game.isFinal && game.home.teamID == "1" && game.home.quarters == [3,0,1])
        row["period"] = 5
        #expect(try BDLNHLParse.game(json(row)).status == "Final / SO")
        row["postseason"] = true
        #expect(try BDLNHLParse.game(json(row)).status == "Final / OT2")
        row["status_state"] = "postponed"
        #expect(try BDLNHLParse.game(json(row)).home.score == nil)
        let box = try BDLNHLParse.box(game, rows: json(r["/nhl/v1/box_scores?game_ids[]=3328325&per_page=100"]!)["data"].array, detail: json(row))
        #expect(box.teams.count == 2 && box.teams.allSatisfy { !$0.players.isEmpty })
        let goalie = try #require(box.teams.flatMap(\.players).first { $0.position == "G" })
        #expect(goalie.stats["SV"] != nil && goalie.stats["TOI"] != nil && goalie.stats["G"] == nil)
        #expect(throws: BDLError.self) { try BDLNHLParse.game(json(row), periods: periods + [periods[0]]) }
    }
    @Test func standingsAndAllFourDivisions() throws {
        let rows = try json(fixture()["/nhl/v1/standings?season=2026"]!)["data"].array
        let standings = try BDLNHLParse.standings(rows, season: 2026)
        #expect(standings.count == 32)
        for conf in ["East","West"] { #expect(LabStandingsDivision.groups(standings, sport: .nhl, conference: conf).allSatisfy { $0.rows.count == 8 }) }
        let boston = try #require(standings.first { $0.id == "1" })
        #expect(boston.points == "27" && boston.overtimeLosses == "1")
        #expect(throws: BDLError.self) { try BDLNHLParse.standings(Array(rows.dropLast()), season: 2026) }
    }
    @Test func membershipZeroMissingAndMultiTeamTotals() throws {
        let skater = try NHLPlayer(json(["id":1,"full_name":"One Skater","position_code":"C","teams":[["id":51,"season":2026],["id":61,"season":2026]]]), season: 2026)
        let goalie = try NHLPlayer(json(["id":2,"full_name":"Two Goalie","position_code":"G","teams":[["id":51,"season":2026]]]), season: 2026)
        let unknown = try NHLPlayer(json(["id":3,"full_name":"Unassigned","position_code":"L"]), season: 2026)
        let feed = NHLPlayers.League(players:[skater,goalie,unknown],stats:[1:NHLSeasonLine(values:["goals":0,"points":1]),2:NHLSeasonLine(values:["saves":0,"goalie_games_played":1]),3:NHLSeasonLine(values:["goals":2])],date:.now,checkedAt:.now)
        let all = BDLNHLParse.leaders(feed, season:2026), team = BDLNHLParse.leaders(feed, team:"1",season:2026)
        #expect(all.categories.first { $0.id == "goals" }?.leaders.first { $0.id == "bdl-nhl-1" }?.teamID == "MULTI")
        #expect(all.categories.first { $0.id == "goals" }?.leaders.first { $0.id == "bdl-nhl-3" }?.teamID == "—")
        #expect(LabLeaderTable.homeRows(team,sport:.nhl,sort:"goals",ascending:false).map(\.athleteID) == ["bdl-nhl-1"])
        #expect(LabLeaderTable.homeRows(team,sport:.nhl,sort:"saves",ascending:false,side:.defense).map(\.athleteID) == ["bdl-nhl-2"])
    }
    @Test func careerCheckpointAndFailureRetainsCompleteSnapshot() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString); defer { try? FileManager.default.removeItem(at:dir) }
        let detail = "/nhl/v1/players?player_ids[]=7&per_page=100"
        let now = "/nhl/v1/players/7/season_stats?season=2026&postseason=false", old = "/nhl/v1/players/7/season_stats?season=2025&postseason=false"
        var routes: [String:[String:Any]] = [detail:["data":[["id":7,"position_code":"C","teams":[["id":51,"season":2026],["id":51,"season":2025]]]]], now:["data":[["name":"goals","value":3]]]]
        NHLStub.reset(routes)
        let players = NHLPlayers(client:client(dir),directory:dir,season:2026)
        do { _ = try await players.career(7,phase:.regular,force:false) { _ in }; Issue.record("Expected missing older season") } catch {}
        #expect(await players.saved(7,phase:.regular) == nil)
        routes[old] = ["data":[["name":"goals","value":4]]]; NHLStub.reset(routes)
        let result = try await players.career(7,phase:.regular,force:false) { _ in }
        #expect(result.complete && result.total?.value(.goals) == 7)
        #expect(!NHLStub.requests.contains(now))
        NHLStub.reset([:])
        do { _ = try await players.career(7,phase:.regular,force:true) { _ in }; Issue.record("Expected failed refresh") } catch {}
        #expect(await players.saved(7,phase:.regular)?.total?.value(.goals) == 7)
    }
    @Test func recordedAllTeamsLeagueColumnsAndBothCareers() async throws {
        guard let path = ProcessInfo.processInfo.environment["HUB_NHL_FIXTURE_PATH"] else { return }
        let routes = try #require(JSONSerialization.jsonObject(with:Data(contentsOf:URL(filePath:path))) as? [String:[String:Any]])
        let dir=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString); defer { try? FileManager.default.removeItem(at:dir) }
        NHLStub.reset(routes)
        let c=client(dir), players=NHLPlayers(client:c,directory:dir,season:2026), provider=BDLNHLProvider(client:c,players:players,season:2026)
        let league = try await players.league(force:false)
        #expect(league.players.count >= 792 && league.stats.count >= 792)
        for team in LabSport.nhl.teams {
            let roster = try await players.roster(team:team.id,force:false)
            #expect(roster.players.count >= 20)
            #expect(try await provider.schedule(team:team.id,force:false).games.count >= 82)
            let feed = try await provider.leaders(team:team.id,force:false)
            #expect(feed.categories.count == NHLPlayerStat.allCases.count && feed.categories.flatMap(\.leaders).allSatisfy { $0.teamID == team.id })
        }
        #expect(try await provider.standings(force:false).count == 32)
        #expect(try await provider.box(game:"bdl-nhl-3328325",force:false).teams.count == 2)
        for id in [358,549] {
            for phase in BDLCareerPhase.allCases {
                let career = try await players.career(id,phase:phase,force:false) { _ in }
                #expect(career.complete)
                if phase == .regular { #expect(career.total?.value(id == 358 ? .points : .saves) != nil) }
            }
        }
        let saved = try #require(await players.cachedLeague())
        #expect(try JSONEncoder().encode(saved).count < 2_097_152)
        NHLStub.reset([:])
        do { _ = try await players.league(force:true); Issue.record("Expected failed force refresh") } catch {}
        #expect(await players.cachedLeague()?.stats.count == league.stats.count)
        #expect(NHLStub.requests.allSatisfy { $0.hasPrefix("/nhl/v1/") })
    }
}
private final class NHLFixtureToken {}
private nonisolated final class NHLStub: URLProtocol, @unchecked Sendable {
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
