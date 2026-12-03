import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct NFLPlayersTests {
    private func json(_ value: Any) throws -> NBAJSON { try NBAParse.json(JSONSerialization.data(withJSONObject: value)) }
    private func player(_ id: Int, name: String = "Test", team: Int = 1) -> [String: Any] {
        ["id": id, "first_name": name, "last_name": "Player", "team": ["id": team], "position_abbreviation": "QB"]
    }
    private func line(_ year: Int, id: Int = 7, postseason: Bool = false, values: [String: Any] = [:]) -> [String: Any] {
        ["player": ["id": id], "season": year, "postseason": postseason].merging(values) { _, new in new }
    }
    private func provider(_ directory: URL, year: Int = 2004) -> NFLPlayers {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [NFLPlayersStub.self]
        return NFLPlayers(client: BDLClient(api: APIClient(session: URLSession(configuration: config)), spacing: 0,
                                           directory: directory, credential: { "fixture" }), directory: directory, season: year)
    }
    @Test func historicalTeamsUseGameTeamsAndSeparateSeasonAndPhase() throws {
        func game(_ team: String, year: Int = 2024, playoffs: Bool = false) throws -> NBAJSON {
            try json(["player": ["id": 7, "team": ["abbreviation": "BUF"]],
                      "team": ["abbreviation": team], "game": ["season": year, "postseason": playoffs]])
        }
        let teams = try NFLSeasonLine.historicalTeams([game("NE"), game("NE"), game("KC")], player: 7, season: 2024, phase: .regular)
        #expect(teams == ["KAN", "NWE"])
        #expect(throws: BDLError.self) { try NFLSeasonLine.historicalTeams([game("NE", year: 2023)], player: 7, season: 2024, phase: .regular) }
        #expect(throws: BDLError.self) { try NFLSeasonLine.historicalTeams([game("NE", playoffs: true)], player: 7, season: 2024, phase: .regular) }
        var line = NFLSeasonLine(try json(["passing_yards": 50]))
        line.teams = teams
        #expect(line.teamLabel == "KAN/NWE")
        #expect(try JSONDecoder().decode(NFLSeasonLine.self, from: JSONEncoder().encode(line)).teams == teams)
        #expect(NFLSeasonLine.total([line])?.teamLabel == "—")
    }
    @Test func biographyUsesOnlyReportedDetailsAndPreservesJerseyZero() throws {
        var row = player(7)
        row.merge(["college": "North Carolina", "age": 24, "height": "6' 4\"", "weight": "225 lbs", "experience": "3rd Season", "jersey_number": "0"]) { _, new in new }
        let result = try NFLPlayer(json(row))
        #expect(result.jersey == "0" && result.position == "QB")
        #expect(Dictionary(uniqueKeysWithValues: result.biography)["College"] == "North Carolina")
        #expect(Dictionary(uniqueKeysWithValues: result.biography)["Age"] == "24")
        #expect(!result.biography.contains { ["Born", "Hometown", "Draft"].contains($0.0) })
        #expect(try NFLPlayer(json(player(8))).biography.isEmpty)
        #expect(throws: BDLError.self) { try NFLPlayer(json(["id": 0])) }
    }
    @Test func totalsKeepUnknownsZeroesAndFractionalSacksAndWeightPercentages() throws {
        let first = NFLSeasonLine(try json(["games_played": 10, "passing_yards": 0, "defensive_sacks": 1.5, "field_goals_made": 1, "field_goal_attempts": 2]))
        let second = NFLSeasonLine(try json(["games_played": 5, "passing_yards": 25, "defensive_sacks": 2, "field_goals_made": 1, "field_goal_attempts": 8, "receiving_yards": 10]))
        let third = NFLSeasonLine(try json(["games_played": 2, "passing_yards": 10, "defensive_sacks": 0.5, "field_goals_made": 0, "field_goal_attempts": 0]))
        let total = try #require(NFLSeasonLine.total([first, second, third]))
        #expect(first.display(.passYards) == "0")
        #expect(total.value(.games) == 17 && total.value(.passYards) == 35 && total.value(.sacks) == 4)
        #expect(total.value(.fgPct) == 20 && total.value(.recYards) == nil)
        #expect(third.value(.fgPct) == nil && total.display(.recYards) == "—")
        #expect(NFLSeasonLine.total([]) == nil)
    }
    @Test func everySortRetainsPlayersAndKeepsMissingLast() throws {
        let players = try [player(1, name: "Zulu"), player(2, name: "Alpha"), player(3, name: "Missing")].map { try NFLPlayer(json($0)) }
        let stats = [1: NFLSeasonLine(try json(["passing_yards": 12])), 2: NFLSeasonLine(try json(["passing_yards": 0]))]
        for stat in NFLPlayerStat.allCases {
            for ascending in [true, false] {
                let sorted = NFLPlayerTable.ordered(players, sort: stat.rawValue, ascending: ascending, name: { $0.name }, id: { $0.id }, line: { stats[$0.id] })
                #expect(Set(sorted.map(\.id)) == [1, 2, 3])
                if stat == .passYards { #expect(sorted.map(\.id) == (ascending ? [2, 1, 3] : [1, 2, 3])) }
            }
        }
        #expect(NFLPlayerGroup.initial(position: "CB") == .defense)
        #expect(NFLPlayerGroup.initial(position: "K") == .kicking)
        #expect(NFLPlayerGroup.initial(position: "KR") == .kicking)
        #expect(NFLPlayerGroup.initial(position: "RB") == .rushing)
        #expect(NFLPlayerGroup.initial(position: "QB") == .passing)
        #expect(NFLPlayerGroup.initial(position: "WR") == .receiving)
        #expect(NFLPlayerGroup.allCases.map(\.rawValue) == ["Passing", "Rushing", "Receiving", "Defense", "Kicking"])
        #expect(Set(NFLPlayerGroup.allCases.flatMap(\.columns)) == Set(NFLPlayerStat.allCases))
        #expect(NFLPlayerGroup.receiving.columns.contains(.recYards))
        #expect(!NFLPlayerGroup.passing.columns.contains(.recYards))
        #expect(!NFLPlayerGroup.passing.columns.contains(.rushYards))
        #expect(NFLPlayerGroup.kicking.columns.contains(.kickYards) && NFLPlayerGroup.kicking.columns.contains(.returnYards))
        #expect(Set(NFLPlayerGroup.homeStats(.offense)) == Set([NFLPlayerGroup.passing, .rushing, .receiving].flatMap(\.columns)))
        #expect(NFLPlayerGroup.homeStats(.defense) == NFLPlayerGroup.defense.columns)
        #expect(NFLPlayerGroup.homeStats(.offense).filter { $0 == .games }.count == 1)
        #expect(!NFLPlayerGroup.homeStats(.offense).contains(.tackles))
    }
    @Test @MainActor func paginatedRosterStatsTeamIsolationForceAndFailedRefresh() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = provider(directory)
        let roster = try NFLPlayers.rosterRoute("17")
        let stats = try await provider.statsRoute(team: "17", season: 2004)
        NFLPlayersStub.reset([
            roster: ["data": [player(7)], "meta": ["next_cursor": 10]],
            roster + "&cursor=10": ["data": [player(8, name: "Lineman")], "meta": [:]],
            stats: ["data": [line(2004, values: ["games_played": 2, "passing_yards": 0])], "meta": [:]]
        ])
        #expect(try await provider.roster(team: "17", force: false).players.count == 2)
        #expect(try await provider.stats(team: "17", force: false).stats[7]?.value(.passYards) == 0)
        #expect(try await provider.cachedRoster(team: "17")?.players.count == 2)
        #expect(try await provider.cachedRoster(team: "20") == nil)
        _ = try await provider.roster(team: "17", force: false)
        #expect(NFLPlayersStub.requests.count == 3)
        _ = try await provider.roster(team: "17", force: true)
        #expect(NFLPlayersStub.requests.count == 5)
        let session = NBASession(team: LabSport.nfl.defaultTeam, provider: BDLNFLProvider.shared, nflPlayerProvider: provider)
        #expect(await session.load("players"))
        #expect(await session.load("player-stats"))
        NFLPlayersStub.reset([:], status: 503)
        #expect(await session.load("players", force: true) == false)
        #expect(session.nflRoster.value?.count == 2 && session.nflRoster.error != nil)
        #expect(session.nflRosterStats.value?[7]?.value(.passYards) == 0)
        NFLPlayersStub.reset([roster: ["data": [player(9, team: 2)], "meta": [:]]])
        await #expect(throws: BDLError.self) { try await provider.roster(team: "17", force: true) }
    }
    @Test func historyResumesAfterFailureNeverTotalsPartialAndSeparatesPlayoffs() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = provider(directory)
        let newest = try await provider.statsRoute(player: 7, season: 2004)
        let middle = try await provider.statsRoute(player: 7, season: 2003)
        let oldest = try await provider.statsRoute(player: 7, season: 2002)
        NFLPlayersStub.reset([
            newest: ["data": [line(2004, values: ["games_played": 3, "passing_yards": 30])], "meta": [:]],
            middle: ["data": [], "meta": [:]]
        ])
        let probe = NFLHistoryProbe()
        await #expect(throws: APIError.self) { try await provider.career(7, phase: .regular, force: false) { await probe.add($0) } }
        #expect(await provider.saved(7, phase: .regular) == nil)
        #expect(await probe.values.contains { $0.seasons[2004] != nil && $0.total == nil })
        NFLPlayersStub.reset([oldest: ["data": [line(2002, values: ["games_played": 2, "passing_yards": 20])], "meta": [:]]])
        let full = try await provider.career(7, phase: .regular, force: false) { _ in }
        #expect(NFLPlayersStub.requests.filter { $0.contains("season_stats") } == [oldest])
        #expect(full.complete && full.total?.value(.passYards) == 50 && full.total?.value(.games) == 5)
        #expect(await provider.saved(7, phase: .playoffs) == nil)
        let playoffRoutes = try await (2002...2004).asyncRoutes(provider: provider)
        NFLPlayersStub.reset(Dictionary(uniqueKeysWithValues: playoffRoutes.map { ($0, ["data": [], "meta": [:]] as [String: Any]) }))
        let playoffs = try await provider.career(7, phase: .playoffs, force: false) { _ in }
        #expect(playoffs.complete && playoffs.seasons.isEmpty && playoffs.total == nil)
        // A forced refresh cannot publish its first page as a complete season.
        NFLPlayersStub.reset([newest: ["data": [line(2004, values: ["passing_yards": 999])], "meta": ["next_cursor": 55]]])
        await #expect(throws: APIError.self) { try await provider.career(7, phase: .regular, force: true) { _ in } }
        #expect(await provider.saved(7, phase: .regular)?.total?.value(.passYards) == 50)
    }
    @Test func wrongHistoryIdentitySeasonPhaseAndRepeatedCursorsFailClosed() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = provider(directory)
        let route = try await provider.statsRoute(player: 7, season: 2004)
        for row in [line(2004, id: 8), line(2003), line(2004, postseason: true)] {
            NFLPlayersStub.reset([route: ["data": [row], "meta": [:]]])
            await #expect(throws: BDLError.self) { try await provider.career(7, phase: .regular, force: true) { _ in } }
        }
        let roster = try NFLPlayers.rosterRoute("17")
        NFLPlayersStub.reset([roster: ["data": [], "meta": ["next_cursor": 5]], roster + "&cursor=5": ["data": [], "meta": ["next_cursor": 5]]])
        await #expect(throws: BDLError.self) { try await provider.roster(team: "17", force: true) }
    }
    @Test @MainActor func allSportsShareCorePagesAndOnlyFootballAddsFantasy() {
        let expected: [NBAPage] = [.today, .stats, .standings, .news, .social, .games]
        for sport in LabSport.allCases {
            let pages = NBAPage.available(for: sport)
            #expect(Set(pages.filter { $0 != .fantasy }) == Set(expected))
            #expect(pages.contains(.fantasy) == (sport == .nfl))
        }
    }
}

private extension ClosedRange where Bound == Int {
    func asyncRoutes(provider: NFLPlayers) async throws -> [String] {
        var routes: [String] = []
        for year in self { routes.append(try await provider.statsRoute(player: 7, season: year, phase: .playoffs)) }
        return routes
    }
}
private actor NFLHistoryProbe {
    var values: [NFLCareerSnapshot] = []
    func add(_ value: NFLCareerSnapshot) { values.append(value) }
}
private nonisolated final class NFLPlayersStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var routes: [String: [String: Any]] = [:]
    nonisolated(unsafe) static var requests: [String] = []
    nonisolated(unsafe) static var status = 200
    static func reset(_ routes: [String: [String: Any]], status: Int = 200) { self.routes = routes; requests = []; self.status = status }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, route = url.path + "?" + (url.query(percentEncoded: false) ?? "")
        Self.requests.append(route)
        let payload = Self.routes[route]
        let code = payload == nil ? (Self.status == 200 ? 503 : Self.status) : Self.status
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: payload ?? [:])) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
