import Foundation
import CryptoKit
import Testing
@testable import Hub_Ball

@MainActor struct HomeScheduleCacheTests {
    private func fixture(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle(for: ScheduleFixtureToken.self).url(forResource: name, withExtension: "json"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    private func savedProvider(_ sport: LabSport, directory: URL, observed: Date) async throws -> (any NBADataProvider, NBAFileCache, String) {
        let client = BDLClient(directory: directory, credential: { nil })
        let route: String, body: [String: Any], provider: any NBADataProvider, prefix: String
        switch sport {
        case .nba:
            route = "/nba/v1/games?team_ids[]=2&seasons[]=\(BDLParse.season())&per_page=100"
            body = try fixture("bdl-schedule"); provider = BDLProvider(client: client); prefix = "bdl-v1-"
        case .nfl:
            route = "/nfl/v1/games?team_ids[]=\(try BDLNFLParse.providerID(sport.defaultTeamID))&seasons[]=2026&season_types[]=2&season_types[]=3&per_page=100"
            body = try fixture("bdl-nfl-schedule"); provider = BDLNFLProvider(client: client, season: 2026); prefix = "nfl-bdl-v1-"
        case .mlb:
            route = "/mlb/v1/games?team_ids[]=\(try BDLMLBParse.providerID(sport.defaultTeamID))&seasons[]=2026&per_page=100"
            body = ["data": [try #require(fixture("bdl-mlb-game")["data"])]]
            provider = BDLMLBProvider(client: client, season: 2026); prefix = "mlb-bdl-v1-"
        case .nhl:
            route = "/nhl/v1/games?team_ids[]=\(try BDLNHLParse.providerID(sport.defaultTeamID))&seasons[]=2026&per_page=100"
            body = try #require(fixture("bdl-nhl-sample")["/nhl/v1/games?game_ids[]=3328325&per_page=100"] as? [String: Any])
            provider = BDLNHLProvider(client: client, season: 2026); prefix = "nhl-bdl-v1-"
        }
        let hash = SHA256.hash(data: Data(route.utf8)).map { String(format: "%02x", $0) }.joined()
        let raw = NBAFileCache(name: "nba-bdl-raw-\(hash).json", directory: directory)
        await raw.write(try JSONEncoder().encode(BDLReceipt(data: JSONSerialization.data(withJSONObject: body), date: observed)))
        return (provider, raw, prefix)
    }
    private func waitForSnapshot(_ session: NBASession) async throws {
        let start = ContinuousClock.now
        while session.schedule.value == nil && start.duration(to: .now) < .seconds(1) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.schedule.value != nil)
        #expect(start.duration(to: .now) < .seconds(1))
        print("Home schedule disk restore: \(session.sport.rawValue), \(start.duration(to: .now))")
    }
    @Test(arguments: LabSport.allCases)
    func startupRestoresGamesWithoutNetworkAndReopensCompactCopy(sport: LabSport) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-3600)
        let (provider, raw, prefix) = try await savedProvider(sport, directory: directory, observed: observed)
        await NBAFileCache(name: "nba-\(prefix)schedule-\(sport.defaultTeamID).json", directory: directory).write(Data("corrupt previous snapshot".utf8))
        let session = NBASession(team: sport.defaultTeam, provider: provider, scheduleCacheDirectory: directory, standingsCacheDirectory: directory)
        try await waitForSnapshot(session)
        let games = try #require(session.schedule.value?.games)
        #expect(!games.isEmpty && games.allSatisfy { $0.home.teamID == sport.defaultTeamID || $0.away.teamID == sport.defaultTeamID })
        #expect(session.schedule.updated == observed && session.schedule.savedSnapshot)
        await raw.remove()
        let client = BDLClient(directory: directory, credential: { nil })
        let reopenedProvider: any NBADataProvider
        switch sport {
        case .nba: reopenedProvider = BDLProvider(client: client)
        case .nfl: reopenedProvider = BDLNFLProvider(client: client, season: 2026)
        case .mlb: reopenedProvider = BDLMLBProvider(client: client, season: 2026)
        case .nhl: reopenedProvider = BDLNHLProvider(client: client, season: 2026)
        }
        #expect(try await reopenedProvider.cachedSchedule(team: sport.defaultTeamID) == nil)
        let reopened = NBASession(team: sport.defaultTeam, provider: reopenedProvider, scheduleCacheDirectory: directory, standingsCacheDirectory: directory)
        try await waitForSnapshot(reopened)
        #expect(reopened.schedule.value?.games.map(\.id) == games.map(\.id))
        #expect(reopened.schedule.updated == observed)
    }
    @Test(arguments: LabSport.allCases, [false, true])
    func gamesStayVisibleWhileRefreshWaitsOrFails(sport: LabSport, fails: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = Date().addingTimeInterval(-3600)
        let team = sport.defaultTeam, opponent = sport.teams.first { $0.id != team.id }!
        let game = NBAGame(id: "saved-game", date: .now.addingTimeInterval(86400),
            home: NBASide(teamID: team.id, abbreviation: team.abbreviation, name: team.fullName, score: nil, quarters: []),
            away: NBASide(teamID: opponent.id, abbreviation: opponent.abbreviation, name: opponent.fullName, score: nil, quarters: []),
            state: "scheduled", status: "Scheduled", completed: false, venue: "", broadcast: "")
        let value = NBASchedule(season: "2026", games: [game])
        let provider = HeldScheduleProvider(value: value, date: observed)
        let session = NBASession(team: team, provider: provider, scheduleCacheDirectory: directory, standingsCacheDirectory: directory)
        // Start the refresh immediately, before the startup restore task finishes.
        let refresh = Task { await session.load("schedule", force: true) }
        for _ in 0..<200 {
            if await provider.calls > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await provider.calls == 1)
        #expect(await provider.forced)
        #expect(await provider.cacheReads == 1)
        #expect(session.schedule.loading && session.homeUpcomingGames.map(\.id) == [game.id])
        #expect(session.schedule.updated == observed && session.schedule.savedSnapshot)
        await provider.release(fails: fails)
        #expect(await refresh.value == !fails)
        #expect(session.homeUpcomingGames.map(\.id) == [game.id])
        if fails {
            #expect(session.schedule.error != nil && session.schedule.updated == observed)
        } else {
            #expect(!session.schedule.savedSnapshot && session.schedule.error == nil)
            #expect(try #require(session.schedule.updated) > observed)
        }
    }
    @Test(arguments: LabSport.allCases)
    func expiredSnapshotsAreNotPublished(sport: LabSport) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (provider, _, _) = try await savedProvider(sport, directory: directory, observed: Date().addingTimeInterval(-8 * 86400))
        #expect(try await provider.cachedSchedule(team: sport.defaultTeamID) == nil)
    }
}

private final class ScheduleFixtureToken {}
private actor HeldScheduleProvider: NBADataProvider {
    let value: NBASchedule
    let date: Date
    var calls = 0, cacheReads = 0
    var forced = false
    private var continuation: CheckedContinuation<NBASchedule, Error>?
    init(value: NBASchedule, date: Date) { self.value = value; self.date = date }
    func cachedSchedule(team: String) async throws -> (value: NBASchedule, date: Date)? {
        cacheReads += 1
        try await Task.sleep(for: .milliseconds(30))
        return (value, date)
    }
    func schedule(team: String, force: Bool) async throws -> NBASchedule {
        calls += 1; forced = force
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func release(fails: Bool) {
        if fails { continuation?.resume(throwing: URLError(.notConnectedToInternet)) }
        else { continuation?.resume(returning: value) }
        continuation = nil
    }
    func standings(force: Bool) async throws -> [NBAStanding] { [] }
    func scoreboard(force: Bool) async throws -> [NBAGame] { [] }
    func scoreboard(on date: Date, force: Bool) async throws -> [NBAGame] { [] }
    func stats(team: String, force: Bool) async throws -> [NBAStat] { [] }
    func leaders(team: String?, force: Bool) async throws -> NBALeaders { throw URLError(.unsupportedURL) }
    func seasonThreePointers(team: String, force: Bool) async throws -> NBALeaders { throw URLError(.unsupportedURL) }
    func news(team: String, force: Bool) async throws -> [NBANewsItem] { [] }
    func box(game: String, force: Bool) async throws -> NBABoxScore { throw URLError(.unsupportedURL) }
}
