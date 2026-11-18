import Foundation
import CryptoKit
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct BDLPlayersTests {
    @Test func playerAndSeasonSortsKeepMissingStatsLastInBothDirections() throws {
        let rows = try NBAParse.json(Data(#"[{"id":1,"first_name":"Zed","last_name":"Player"},{"id":2,"first_name":"Amy","last_name":"Player"},{"id":3,"first_name":"Missing","last_name":"Stats"}]"#.utf8)).array
        let players = try rows.map(BDLPlayer.init)
        let high = try BDLCareerLine(seasonAverages: NBAParse.json(Data(#"{"gp":2,"pts":30}"#.utf8)))
        let low = try BDLCareerLine(seasonAverages: NBAParse.json(Data(#"{"gp":2,"pts":10}"#.utf8)))
        let missing = try BDLCareerLine(seasonAverages: NBAParse.json(Data(#"{"gp":2}"#.utf8)))
        let stats = [1: high, 2: low]
        #expect(BDLPlayerTable.players(players, stats: stats, sort: "pts", ascending: false).map(\.id) == [1, 2, 3])
        #expect(BDLPlayerTable.players(players, stats: stats, sort: "pts", ascending: true).map(\.id) == [2, 1, 3])
        #expect(BDLPlayerTable.players(players, stats: stats, sort: "name", ascending: true).map(\.id) == [2, 3, 1])
        let snapshot = BDLCareerSnapshot(seasons: [2024: high, 2025: low, 2026: missing], updated: .now, latestCheckedSeason: 2026)
        #expect(BDLPlayerTable.seasons(snapshot, sort: "pts", ascending: false, perGame: true) == [2024, 2025, 2026])
        #expect(BDLPlayerTable.seasons(snapshot, sort: "pts", ascending: true, perGame: true) == [2025, 2024, 2026])
        #expect(BDLPlayerTable.seasons(snapshot, sort: "season", ascending: false, perGame: true) == [2026, 2025, 2024])
    }

    @Test func rosterRestoresOnlySelectedTeamsFromCompleteLeagueCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let route = "/nba/v1/players/active?per_page=100"
        let body = #"{"data":[{"id":70,"first_name":"Jaylen","last_name":"Brown","team":{"id":2}},{"id":237,"first_name":"LeBron","last_name":"James","team":{"id":14}}],"meta":{}}"#
        let observed = Date().addingTimeInterval(-3600)
        let hash = SHA256.hash(data: Data(route.utf8)).map { String(format: "%02x", $0) }.joined()
        let cache = NBAFileCache(name: "nba-bdl-raw-\(hash).json", directory: directory)
        await cache.write(try JSONEncoder().encode(BDLReceipt(data: Data(body.utf8), date: observed)))
        let provider = BDLPlayers(client: BDLClient(directory: directory, credential: { nil }), directory: directory)
        let boston = try await provider.roster(teamID: "2", force: false)
        let lakers = try await provider.roster(teamID: "13", force: false)
        #expect(boston.players.map(\.id) == [70])
        #expect(lakers.players.map(\.id) == [237])
        #expect(boston.date == observed && lakers.date == observed)
        #expect(try BDLPlayers.rosterRoute(teamID: "13") == "/nba/v1/players/active?team_ids[]=14&per_page=100")
    }

    @Test func cachedAverageAppearsBeforeNetworkAndNeverInventsExactTotals() async throws {
        let stats = try NBAParse.json(Data(#"{"gp":7,"pts":22.3,"fg_pct":0.456,"tov":2.1,"min":31.5}"#.utf8))
        let line = try BDLCareerLine(seasonAverages: stats)
        #expect(line.value(.pts, perGame: true) == 22.3)
        #expect(line.value(.pts, perGame: false) == nil)
        #expect(line.value(.fgPct, perGame: false) == 45.6)
        #expect(line.value(.turnover, perGame: true) == 2.1)
        #expect(line.value(.games, perGame: false) == 7)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let year = BDLParse.season()
        let route = "/nba/v1/season_averages/general?season=\(year)&season_type=regular&type=base&per_page=100"
        let body = #"{"data":[{"player":{"id":7},"stats":{"gp":7,"pts":22.3}}],"meta":{}}"#
        let hash = SHA256.hash(data: Data(route.utf8)).map { String(format: "%02x", $0) }.joined()
        let cache = NBAFileCache(name: "nba-bdl-raw-\(hash).json", directory: directory)
        await cache.write(try JSONEncoder().encode(BDLReceipt(data: Data(body.utf8), date: .now)))
        let provider = BDLPlayers(client: BDLClient(directory: directory, credential: { nil }), directory: directory)
        let probe = CareerProgressProbe()
        do {
            _ = try await provider.career(7, phase: .regular, saved: nil, force: false) { await probe.add($0) }
            Issue.record("Network credentials are deliberately absent")
        } catch BDLError.missingKey {}
        let updates = await probe.updates
        #expect(updates.first?.recentSeasons?.seasons[year]?.value(.pts, perGame: true) == 22.3)
        #expect(updates.first?.gamesLoaded == 0)
    }

    @Test func recentSeasonPublishesBeforeCareerAndRetryResumesAfterRawCacheEviction() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CareerSpeedProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let route = "/nba/v1/stats?player_ids[]=7&season_type=regular&per_page=100"
        let year = BDLParse.season()
        let recent = #"{"player":{"id":7},"game":{"id":1,"season":YEAR,"status_state":"final"},"min":"20","pts":16}"#
            .replacingOccurrences(of: "YEAR", with: String(year))
        let older = #"{"player":{"id":7},"game":{"id":2,"season":2023,"status_state":"final"},"min":"32","pts":20}"#
        CareerSpeedProtocol.responses = [
            route + "&seasons[]=\(year)": (200, "{\"data\":[\(recent)],\"meta\":{}}"),
            route + "&seasons[]=\(year - 1)": (200, #"{"data":[],"meta":{}}"#),
            route: (200, "{\"data\":[\(recent)],\"meta\":{\"next_cursor\":23}}"),
            route + "&cursor=23": (500, "{}")
        ]
        CareerSpeedProtocol.requests = []
        let probe = CareerProgressProbe()
        func provider() -> BDLPlayers {
            BDLPlayers(client: BDLClient(api: APIClient(session: session), spacing: 0,
                                        directory: directory, credential: { "test-key" }), directory: directory)
        }
        do {
            _ = try await provider().career(7, phase: .regular, saved: nil, force: false) { await probe.add($0) }
            Issue.record("The failing history page should throw")
        } catch APIError.http(let status) { #expect(status == 500) }
        let updates = await probe.updates
        #expect(updates.contains { $0.gamesLoaded == 0 && $0.recentSeasons?.seasons[year]?.value(.pts, perGame: false) == 16 })
        #expect(await provider().saved(7, phase: .regular) == nil)
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where file.lastPathComponent.hasPrefix("nba-bdl-raw-") { try FileManager.default.removeItem(at: file) }
        CareerSpeedProtocol.responses[route + "&cursor=23"] = (200, "{\"data\":[\(older)],\"meta\":{}}")
        CareerSpeedProtocol.requests = []
        let result = try await provider().career(7, phase: .regular, saved: nil, force: false) { _ in }
        #expect(CareerSpeedProtocol.requests == [route + "&cursor=23"])
        #expect(result.total.games == 2 && result.total.value(.pts, perGame: false) == 36)
        #expect(await provider().saved(7, phase: .regular)?.total.games == 2)
    }

    @Test func careerUsesFinalGamesAndWeightedShootingAcrossSeasonsAndTeams() throws {
        let rows = try NBAParse.json(Data("""
        [
          {"player":{"id":7},"game":{"id":1,"season":2024,"status_state":"final"},"team":{"abbreviation":"BOS"},
           "min":"20:30","pts":20,"fgm":1,"fga":2,"ftm":0,"fta":0,"plus_minus":0},
          {"player":{"id":7},"game":{"id":2,"season":2024,"status_state":"final"},"team":{"abbreviation":"DAL"},
           "min":"5","pts":4,"fgm":1,"fga":8,"ftm":0,"fta":0,"plus_minus":2},
          {"player":{"id":7},"game":{"id":3,"season":2023,"status":"Final"},"team":{"abbreviation":"BOS"},
           "min":"0","pts":2,"fgm":1,"fga":2,"ftm":0,"fta":0},
          {"player":{"id":7},"game":{"id":4,"season":2024,"status_state":"in_progress"},"min":"20","pts":50},
          {"player":{"id":7},"game":{"id":5,"season":2024,"status_state":"final","postponed":true},"min":"20","pts":50},
          {"player":{"id":7},"game":{"id":6,"season":2024,"status_state":"final"},"min":"0:00","pts":0}
        ]
        """.utf8)).array
        var accumulator = BDLCareerAccumulator()
        try accumulator.ingest(Array(rows.prefix(3)), playerID: 7)
        try accumulator.ingest(rows, playerID: 7) // Overlapping pages must not double-count.
        let snapshot = BDLCareerSnapshot(seasons: accumulator.seasons, updated: .now, latestCheckedSeason: 2024)
        let season = try #require(snapshot.seasons[2024])
        #expect(season.teams == ["BOS", "DAL"])
        #expect(season.value(.fgPct, perGame: true) == 20)
        #expect(season.value(.min, perGame: true) == 12.75)
        #expect(snapshot.total.games == 3)
        #expect(snapshot.total.value(.pts, perGame: false) == 26)
        #expect(snapshot.total.value(.fgPct, perGame: false) == 25)
        #expect(snapshot.total.value(.plusMinus, perGame: false) == nil)
        #expect(snapshot.total.value(.ftPct, perGame: false) == nil)
        #expect(throws: BDLError.self) { try accumulator.ingest(rows, playerID: 8) }
    }
}

private actor CareerProgressProbe {
    var updates: [BDLCareerProgress] = []
    func add(_ update: BDLCareerProgress) { updates.append(update) }
}

private nonisolated final class CareerSpeedProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var requests: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let route = url.path + "?" + (url.query(percentEncoded: false) ?? "")
        Self.requests.append(route)
        let (status, body) = Self.responses[route] ?? (404, "{}")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status,
                            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
