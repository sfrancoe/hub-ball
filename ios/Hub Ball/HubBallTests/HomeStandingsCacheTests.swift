import Foundation
import CryptoKit
import Testing
@testable import Hub_Ball

@MainActor struct HomeStandingsCacheTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle(for: StandingsFixtureToken.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }
    private func rows() throws -> [NBAStanding] {
        try BDLParse.standings(NBAParse.json(fixture("bdl-standings"))["data"].array)
    }
    private func savedProvider(_ sport: LabSport, directory: URL, observed: Date) async throws -> (any NBADataProvider, NBAFileCache, String) {
        let route: String, body: Data, provider: any NBADataProvider, prefix: String
        let client = BDLClient(directory: directory, credential: { nil })
        switch sport {
        case .nba:
            route = "/nba/v1/standings?season=\(BDLParse.season())"; body = try fixture("bdl-standings")
            provider = BDLProvider(client: client); prefix = "bdl-v1-"
        case .nfl:
            route = "/nfl/v1/standings?season=2026"; body = try fixture("bdl-nfl-standings")
            provider = BDLNFLProvider(client: client, season: 2026); prefix = "nfl-bdl-v1-"
        case .mlb:
            route = "/mlb/v1/standings?season=2026"; body = try fixture("bdl-mlb-standings")
            provider = BDLMLBProvider(client: client, season: 2026); prefix = "mlb-bdl-v1-"
        case .nhl:
            route = "/nhl/v1/standings?season=2026"
            let sample = try #require(JSONSerialization.jsonObject(with: fixture("bdl-nhl-sample")) as? [String: Any])
            body = try JSONSerialization.data(withJSONObject: try #require(sample[route]))
            provider = BDLNHLProvider(client: client, season: 2026); prefix = "nhl-bdl-v1-"
        }
        let hash = SHA256.hash(data: Data(route.utf8)).map { String(format: "%02x", $0) }.joined()
        let raw = NBAFileCache(name: "nba-bdl-raw-\(hash).json", directory: directory)
        await raw.write(try JSONEncoder().encode(BDLReceipt(data: body, date: observed)))
        return (provider, raw, prefix)
    }
    private func waitForSnapshot(_ session: NBASession) async throws {
        let clock = ContinuousClock(), start = ContinuousClock.now
        while session.standings.value == nil && start.duration(to: clock.now) < .seconds(1) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.standings.value != nil)
        #expect(start.duration(to: clock.now) < .seconds(1))
        print("Home standings disk restore: \(session.sport.rawValue), \(start.duration(to: clock.now))")
    }
    @Test(arguments: [LabSport.nba, .nfl, .mlb, .nhl])
    func startupRestoresRawStandingsWithoutCredentialsAndPersistsCompactCopy(sport: LabSport) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-3600)
        let (provider, raw, prefix) = try await savedProvider(sport, directory: directory, observed: observed)
        let compact = NBAFileCache(name: "nba-\(prefix)standings.json", directory: directory)
        await compact.write(Data("corrupt prior snapshot".utf8))
        let session = NBASession(team: sport.defaultTeam, provider: provider, standingsCacheDirectory: directory)
        try await waitForSnapshot(session)
        #expect(session.standing != nil && session.standings.savedSnapshot)
        #expect(session.standings.updated == observed)
        #expect(session.standings.value?.count == sport.teams.count)
        // A subsequent launch needs only the protected compact snapshot.
        await raw.remove()
        let reopened = NBASession(team: sport.defaultTeam, provider: provider, standingsCacheDirectory: directory)
        try await waitForSnapshot(reopened)
        #expect(reopened.standings.updated == observed && reopened.standing != nil)
    }
    @Test(arguments: [30.0, 3600.0])
    func cachedRowsStayVisibleDuringDueOrForcedRefresh(age: TimeInterval) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-age)
        let provider = HeldStandingsProvider(rows: try rows(), date: observed)
        let session = NBASession(team: LabSport.nba.defaultTeam, provider: provider, standingsCacheDirectory: directory)
        try await waitForSnapshot(session)
        if age < 300 {
            #expect(await session.load("standings"))
            #expect(await provider.calls == 0)
        }
        let refresh = Task { await session.load("standings", force: age < 300) }
        for _ in 0..<200 {
            if await provider.calls > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await provider.calls == 1)
        #expect(session.standings.loading && session.standing != nil)
        #expect(session.standings.updated == observed && session.standings.savedSnapshot)
        await provider.release()
        #expect(await refresh.value)
        #expect(!session.standings.savedSnapshot && session.standings.error == nil)
    }
    @Test(arguments: [LabSport.nba, .nfl, .mlb, .nhl])
    func expiredProviderSnapshotsAreNotPublished(sport: LabSport) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (provider, _, _) = try await savedProvider(sport, directory: directory, observed: Date().addingTimeInterval(-8 * 86400))
        #expect(try await provider.cachedStandings() == nil)
    }
    @Test func allFourCompactStandingsSurviveNormalProfileCachePressure() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let names = ["bdl-v1-", "nfl-bdl-v1-", "mlb-bdl-v1-", "nhl-bdl-v1-"].map { "nba-\($0)standings.json" }
        let bytes = Data("saved standings".utf8)
        for name in names { await NBAFileCache(name: name, directory: directory).write(bytes) }
        for id in 0..<135 {
            await NBAFileCache(name: "nba-bdl-career-v1-\(id).json", directory: directory).write(Data(repeating: 1, count: 1024))
        }
        for name in names { #expect(await NBAFileCache(name: name, directory: directory).read() == bytes) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count <= 128)
    }
}

private final class StandingsFixtureToken {}
private actor HeldStandingsProvider: NBADataProvider {
    let rows: [NBAStanding]
    let date: Date
    var calls = 0
    private var continuation: CheckedContinuation<[NBAStanding], Never>?
    init(rows: [NBAStanding], date: Date) { self.rows = rows; self.date = date }
    func cachedStandings() -> (value: [NBAStanding], date: Date)? { (rows, date) }
    func standings(force: Bool) async throws -> [NBAStanding] {
        calls += 1
        return await withCheckedContinuation { continuation = $0 }
    }
    func release() { continuation?.resume(returning: rows); continuation = nil }
    func schedule(team: String, force: Bool) async throws -> NBASchedule { throw URLError(.unsupportedURL) }
    func scoreboard(force: Bool) async throws -> [NBAGame] { [] }
    func scoreboard(on date: Date, force: Bool) async throws -> [NBAGame] { [] }
    func stats(team: String, force: Bool) async throws -> [NBAStat] { [] }
    func leaders(team: String?, force: Bool) async throws -> NBALeaders { throw URLError(.unsupportedURL) }
    func seasonThreePointers(team: String, force: Bool) async throws -> NBALeaders { throw URLError(.unsupportedURL) }
    func news(team: String, force: Bool) async throws -> [NBANewsItem] { [] }
    func box(game: String, force: Bool) async throws -> NBABoxScore { throw URLError(.unsupportedURL) }
}
