import Foundation
import CryptoKit
import Testing
@testable import Hub_Ball

@MainActor struct HomeLeaderCacheTests {
    private func feed(team: String = "2") -> NBALeaders {
        NBALeaders(season: "Saved test season", categories: LabSport.nba.tableLeaderColumns(.offense).map { column in
            NBALeaderCategory(id: column.id, label: column.label, abbreviation: column.short, leaders: [
                NBALeader(id: "bdl-1", name: "Saved Player", teamID: team, display: "12", value: 12)
            ])
        })
    }
    private func session(_ directory: URL, provider: BDLProvider? = nil) -> NBASession {
        NBASession(team: .boston, provider: provider ?? BDLProvider(client: BDLClient(directory: directory, credential: { nil })),
                   leaderCacheDirectory: directory, scheduleCacheDirectory: directory, standingsCacheDirectory: directory)
    }
    private func waitForHome(_ session: NBASession) async throws {
        let start = ContinuousClock.now
        while session.teamLeaders.value == nil && start.duration(to: .now) < .seconds(1) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.teamLeaders.value != nil)
        #expect(start.duration(to: .now) < .seconds(1))
        print("NBA Home stats startup restore: \(start.duration(to: .now))")
    }
    private func save(_ name: String, value: NBALeaders, observed: Date, directory: URL) async throws {
        let saved = NBASection<NBALeaders>.Saved(date: observed, value: value)
        await NBAFileCache(name: "nba-bdl-v1-leaders-table-v2-\(name).json", directory: directory).write(try JSONEncoder().encode(saved))
    }

    @Test func teamStatsRestoreAtStartupWithoutCredentialsAndSurviveFailedRefresh() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-7200)
        try await save("2", value: feed(), observed: observed, directory: directory)
        let home = session(directory)
        try await waitForHome(home) // No load(), visible page or network needed.
        #expect(home.teamLeaders.updated == observed && home.teamLeaders.savedSnapshot && !home.teamLeaders.isFresh)
        #expect(home.teamLeaders.value?.categories.count == LabSport.nba.tableLeaderColumns(.offense).count)
        #expect(!(await home.load("leaders", force: true)))
        #expect(home.teamLeaders.value != nil && home.teamLeaders.updated == observed)
    }

    @Test func rawFallbackPersistsCompactStatsAndReopensWithNewProvider() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-7200)
        let inputs = [
            ("/nba/v1/season_averages/general?season=\(BDLParse.season())&season_type=regular&type=base&per_page=100", #"{"data":[{"player":{"id":1,"first_name":"Saved","last_name":"Player"},"stats":{"team_count":1,"pts":20.1,"pf":2.3}}],"meta":{}}"#),
            ("/nba/v1/players/active?per_page=100", #"{"data":[{"id":1,"team":{"id":2}}],"meta":{}}"#)
        ]
        var raw: [NBAFileCache] = []
        for (route, body) in inputs {
            let hash = SHA256.hash(data: Data(route.utf8)).map { String(format: "%02x", $0) }.joined()
            let file = NBAFileCache(name: "nba-bdl-raw-\(hash).json", directory: directory)
            await file.write(try JSONEncoder().encode(BDLReceipt(data: Data(body.utf8), date: observed)))
            raw.append(file)
        }
        let first = session(directory)
        try await waitForHome(first)
        #expect(first.teamLeaders.updated == observed)
        for file in raw { await file.remove() }
        await NBAFileCache(name: "nba-bdl-v1-leaders-table-v2-league.json", directory: directory).remove()
        let reopened = session(directory)
        try await waitForHome(reopened)
        #expect(reopened.teamLeaders.value?.categories.first?.leaders.first?.name == "Saved Player")
        #expect(reopened.teamLeaders.updated == observed && reopened.teamLeaders.savedSnapshot)
    }

    @Test func selectedTeamDerivesFromSavedLeagueAndExpiredStatsStayUnavailable() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-7200)
        try await save("league", value: feed(), observed: observed, directory: directory)
        let home = session(directory)
        try await waitForHome(home)
        #expect(home.teamLeaders.updated == observed)
        let file = NBAFileCache(name: "nba-bdl-v1-leaders-table-v2-2.json", directory: directory)
        let data = try #require(await file.read())
        #expect(try JSONDecoder().decode(NBASection<NBALeaders>.Saved.self, from: data).date == observed)
        try await save("2", value: feed(), observed: Date().addingTimeInterval(-8 * 86400), directory: directory)
        try await save("league", value: feed(), observed: Date().addingTimeInterval(-8 * 86400), directory: directory)
        let provider = BDLProvider(client: BDLClient(directory: directory, credential: { nil }))
        let expired = session(directory, provider: provider)
        await expired.restoreBDLLeaders(provider: provider)
        #expect(expired.teamLeaders.value == nil && expired.leagueLeaders.value == nil)
    }

    @Test func cachePressureRetainsHomeStatsWithinExistingBounds() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-7200)
        try await save("2", value: feed(), observed: observed, directory: directory)
        try await save("league", value: feed(), observed: observed, directory: directory)
        for index in 0..<140 {
            await NBAFileCache(name: "nba-bdl-raw-pressure-\(index).json", directory: directory).write(Data(repeating: 65, count: 65536))
        }
        let home = session(directory)
        try await waitForHome(home)
        #expect(home.teamLeaders.updated == observed)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        #expect(files.count <= 128)
        let bytes = try files.reduce(0) { try $0 + $1.resourceValues(forKeys: [.fileSizeKey]).fileSize! }
        #expect(bytes <= 8_388_608)
    }

    @Test func savedStatsRemainVisibleWhileForcedRefreshWaitsForFiveSecondGate() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-7200)
        try await save("2", value: feed(), observed: observed, directory: directory)
        try JSONEncoder().encode(Date().addingTimeInterval(5)).write(to: directory.appending(path: "nba-bdl-request-gate-paid-v1.json"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HomeStatsNoNetworkProtocol.self]
        let client = BDLClient(api: APIClient(session: URLSession(configuration: configuration)), directory: directory, credential: { "synthetic-test-key" })
        let provider = BDLProvider(client: client)
        let home = session(directory, provider: provider)
        let refresh = Task { await home.load("leaders", force: true) }
        try await waitForHome(home)
        for _ in 0..<100 {
            if home.teamLeaders.loading { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(home.teamLeaders.loading && home.teamLeaders.updated == observed && home.teamLeaders.savedSnapshot)
        await provider.cancelPending()
        #expect(!(await refresh.value))
        #expect(home.teamLeaders.value != nil && home.teamLeaders.updated == observed)
    }
}

nonisolated private final class HomeStatsNoNetworkProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}
