import Foundation

nonisolated struct NBANewspaperSource: Codable, Hashable, Identifiable, Sendable {
    let key: String
    let name: String
    let url: URL
    var id: String { key }
}

nonisolated struct NBANewspaperSnapshot: Codable, Sendable {
    let teamId: String
    let sourceKey: String
    let feed: NewsFeed
}

nonisolated struct NBANewspaperProvider: Sendable {
    static let baseURL = URL(string: "https://raw.githubusercontent.com/sfrancoe/hub-ball/lab-data/nba-news/data/nba")!
    let api: APIClient
    let baseURL: URL
    init(api: APIClient = .shared, baseURL: URL = Self.baseURL) {
        self.api = api
        self.baseURL = baseURL
    }

    @concurrent func feed(team: NBATeam, source: NBANewspaperSource, force: Bool) async throws -> NBANewspaperSnapshot {
        let url = baseURL.appending(path: "\(team.abbreviation)/\(source.key).json")
        let data = try await api.data(.url(url), cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
        let snapshot = try await api.decode(NBANewspaperSnapshot.self, from: data)
        try Task.checkCancellation()
        try NBAParse.require(snapshot.teamId == team.id && snapshot.sourceKey == source.key
                            && snapshot.feed.sourceUrl == source.url.absoluteString
                            && FeedDate.date(from: snapshot.feed.generatedAt) != nil
                            && !snapshot.feed.articles.isEmpty)
        try NBAParse.require(snapshot.feed.articles.allSatisfy {
            guard let url = URL.safeWeb($0.url) else { return false }
            return url.scheme == "https" && url.host == source.url.host
        })
        return snapshot
    }
}

@MainActor final class NBANewspaperSection: Identifiable {
    let source: NBANewspaperSource
    let section: NBASection<NBANewspaperSnapshot>
    var id: String { source.key }
    init(team: NBATeam, source: NBANewspaperSource) {
        self.source = source
        section = NBASection(key: "newspaper-\(team.id)-\(source.key)")
    }
}
