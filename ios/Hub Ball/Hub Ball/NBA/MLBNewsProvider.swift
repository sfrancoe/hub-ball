import Foundation

/// Statistics use BALLDONTLIE; original headlines come from each club's MLB RSS.
nonisolated struct MLBNewsProvider: Sendable {
    static let slugs = ["ARI": "dbacks", "ATH": "athletics", "ATL": "braves", "BAL": "orioles", "BOS": "redsox",
        "CHC": "cubs", "CHW": "whitesox", "CIN": "reds", "CLE": "guardians", "COL": "rockies", "DET": "tigers",
        "HOU": "astros", "KC": "royals", "LAA": "angels", "LAD": "dodgers", "MIA": "marlins", "MIL": "brewers",
        "MIN": "twins", "NYM": "mets", "NYY": "yankees", "PHI": "phillies", "PIT": "pirates", "SD": "padres",
        "SF": "giants", "SEA": "mariners", "STL": "cardinals", "TB": "rays", "TEX": "rangers", "TOR": "bluejays", "WSH": "nationals"]
    let api: APIClient
    init(api: APIClient = .shared) { self.api = api }
    static func site(_ team: NBATeam) -> URL? { slugs[team.abbreviation].flatMap { URL(string: "https://www.mlb.com/\($0)") } }
    @concurrent func news(team: String, force: Bool) async throws -> [NBANewsItem] {
        guard let team = LabSport.mlb.team(team), let site = Self.site(team) else { throw BDLError.invalidResponse }
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1" {
            return try Self.parse(Data((ProcessInfo.processInfo.environment["MLB_UI_NEWS_FIXTURE"] ?? "<rss><channel/></rss>").utf8), team: team)
        }
        #endif
        let data = try await api.data(.url(site.appending(path: "feeds/news/rss.xml")), cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
        return try Self.parse(data, team: team)
    }
    static func parse(_ data: Data, team: NBATeam) throws -> [NBANewsItem] {
        guard data.count <= 2_097_152 else { throw BDLError.invalidResponse }
        let delegate = NFLRSSParser(host: "mlb.com", source: team.fullName)
        let parser = XMLParser(data: data); parser.shouldResolveExternalEntities = false; parser.delegate = delegate
        guard parser.parse(), delegate.sawRSS else { throw BDLError.invalidResponse }
        return delegate.items.sorted { $0.date > $1.date }
    }
}
