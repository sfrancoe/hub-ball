import Foundation

/// BALLDONTLIE has no news endpoint. Public RSS supplies original headlines independently of stats.
nonisolated struct NHLNewsProvider: Sendable {
    let api: APIClient
    init(api: APIClient = .shared) { self.api = api }
    @concurrent func news(team: String, force: Bool) async throws -> [NBANewsItem] {
        guard let resolved = LabSport.nhl.team(team) else { throw BDLError.invalidResponse }
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1" {
            let fixture = ProcessInfo.processInfo.environment["NHL_UI_NEWS_FIXTURE"] ?? "{\"articles\":[]}"
            return try NBAParse.news(NBAParse.json(Data(fixture.utf8)), team: team)
        }
        #endif
        return try await LabPressProvider(api: api).nationalRSS(team: resolved, force: force)
    }
}
