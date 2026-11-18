import Foundation

/// BALLDONTLIE has no news endpoint. Preserve the existing publisher feed,
/// independently of the statistics adapter, without rewriting its headlines.
nonisolated struct NHLNewsProvider: Sendable {
    let api: APIClient
    init(api: APIClient = .shared) { self.api = api }
    @concurrent func news(team: String, force: Bool) async throws -> [NBANewsItem] {
        guard LabSport.nhl.team(team) != nil else { throw BDLError.invalidResponse }
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1" {
            let fixture = ProcessInfo.processInfo.environment["NHL_UI_NEWS_FIXTURE"] ?? "{\"articles\":[]}"
            return try NBAParse.news(NBAParse.json(Data(fixture.utf8)), team: team)
        }
        #endif
        let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/hockey/nhl/news?team=\(team)&limit=30")!
        let data = try await api.data(.url(url), cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
        return try NBAParse.news(NBAParse.json(data), team: team)
    }
}
