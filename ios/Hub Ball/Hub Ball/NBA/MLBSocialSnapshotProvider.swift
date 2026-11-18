import Foundation

/// Read MLB from the same published Lab data branch as the other three sports.
nonisolated struct MLBSocialSnapshotProvider: Sendable {
    let api: APIClient
    init(api: APIClient = .shared) { self.api = api }
    static func snapshotURL(team: NBATeam) throws -> URL {
        guard team.sport == .mlb, let id = team.hubTeamID, HubTeam(rawValue: id) != nil else { throw BDLError.invalidResponse }
        let root = NBASocialSnapshotProvider.baseURL.replacingOccurrences(of: "/data/nba", with: "/data/mlb")
        return URL(string: "\(root)/\(team.abbreviation)/x-feed.json")!
    }
    static func parse(_ data: Data, team: NBATeam) throws -> NBASocialFeed {
        guard team.sport == .mlb, let id = team.hubTeamID, let hub = HubTeam(rawValue: id), data.count <= 2_097_152 else { throw BDLError.invalidResponse }
        let feed = try JSONDecoder().decode(NBASocialFeed.self, from: data)
        let expected = id == "boston" ? "https://x.com/i/lists/1431748439818346496" : "https://x.com/\(hub.xHandle)"
        guard feed.teamID == team.id, feed.sport == "mlb", feed.sourceURL == expected,
              feed.permitted, feed.generatedDate != nil, feed.likesDate != nil else { throw BDLError.invalidResponse }
        return feed
    }
    @concurrent func feed(team: NBATeam, force: Bool) async throws -> NBASocialFeed {
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1" {
            guard let fixture = ProcessInfo.processInfo.environment["MLB_UI_SOCIAL_FIXTURE"] else { throw URLError(.notConnectedToInternet) }
            return try Self.parse(Data(fixture.utf8), team: team)
        }
        #endif
        let data = try await api.data(.url(Self.snapshotURL(team: team)), cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
        return try Self.parse(data, team: team)
    }
}
