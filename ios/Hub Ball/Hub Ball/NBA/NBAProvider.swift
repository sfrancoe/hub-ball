import Foundation

/// The UI consumes these models, never a provider's JSON. A licensed provider can
/// replace this private research adapter without changing navigation or stores.
nonisolated protocol NBADataProvider: Sendable {
    var snapshotCacheNamespace: String? { get }
    func schedule(team: String, force: Bool) async throws -> NBASchedule
    func cachedSchedule(team: String) async throws -> (value: NBASchedule, date: Date)?
    func scoreboard(force: Bool) async throws -> [NBAGame]
    func scoreboard(on date: Date, force: Bool) async throws -> [NBAGame]
    func standings(force: Bool) async throws -> [NBAStanding]
    func cachedStandings() async throws -> (value: [NBAStanding], date: Date)?
    func stats(team: String, force: Bool) async throws -> [NBAStat]
    func leaders(team: String?, force: Bool) async throws -> NBALeaders
    func seasonThreePointers(team: String, force: Bool) async throws -> NBALeaders
    func news(team: String, force: Bool) async throws -> [NBANewsItem]
    func box(game: String, force: Bool) async throws -> NBABoxScore
}

nonisolated extension NBADataProvider {
    var snapshotCacheNamespace: String? { nil }
    func cachedSchedule(team: String) async throws -> (value: NBASchedule, date: Date)? { nil }
    func cachedStandings() async throws -> (value: [NBAStanding], date: Date)? { nil }
}

/// No key, subscription, AI calls, or production Netlify changes. Research only:
/// public accessibility is not a commercial redistribution grant (docs/nba).
nonisolated struct ESPNResearchProvider: NBADataProvider {
    let api: APIClient
    let sport: LabSport
    init(api: APIClient = .shared, sport: LabSport = .nba) { self.api = api; self.sport = sport }
    @concurrent private func request(_ route: String, version: String = "site/v2", force: Bool) async throws -> NBAJSON {
        guard sport != .nfl && sport != .nhl else { throw BDLError.invalidResponse }
        let url = URL(string: "https://site.api.espn.com/apis/\(version)/sports/\(sport.path)/\(route)")!
        let data = try await api.data(.url(url), cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
        try Task.checkCancellation()
        return try NBAParse.json(data)
    }
    func schedule(team: String, force: Bool) async throws -> NBASchedule {
        let route = "teams/\(team)/schedule"
        let json = try await request(route + (sport == .mlb ? "?seasontype=2" : ""), force: force)
        try NBAParse.require(json["team"]["id"].string == team)
        let schedule = try NBAParse.schedule(json)
        try NBAParse.require(schedule.games.allSatisfy { $0.home.teamID == team || $0.away.teamID == team })
        if sport == .mlb {
            // Include postseason results after the complete regular-season schedule.
            let current = try await request(route, force: force)
            try NBAParse.require(current["team"]["id"].string == team)
            let extra = try NBAParse.schedule(current)
            try NBAParse.require(extra.games.allSatisfy { $0.home.teamID == team || $0.away.teamID == team })
            let combined = Dictionary((schedule.games + extra.games).map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            return NBASchedule(season: schedule.season, games: combined.values.sorted { $0.date < $1.date })
        }
        return schedule
    }
    func scoreboard(force: Bool) async throws -> [NBAGame] {
        let json = try await request("scoreboard", force: force)
        try NBAParse.require(json["events"].exists)
        return json["events"].array.compactMap(NBAParse.game)
    }
    func scoreboard(on date: Date, force: Bool) async throws -> [NBAGame] {
        // Fetch both provider dates touched by the local day, then filter locally.
        // ESPN's date buckets use Eastern time, while the UI uses the phone's zone.
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.dateFormat = "yyyyMMdd"
        let dates = Set([formatter.string(from: start), formatter.string(from: end.addingTimeInterval(-1))])
        let games = try await withThrowingTaskGroup(of: [NBAGame].self, returning: [NBAGame].self) { group in
            for day in dates {
                group.addTask {
                    let json = try await request("scoreboard?dates=\(day)&limit=100", force: force)
                    try NBAParse.require(json["events"].exists)
                    return json["events"].array.compactMap(NBAParse.game)
                }
            }
            var all: [NBAGame] = []
            for try await day in group { all += day }
            return all
        }
        return Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values
            .filter { $0.date >= start && $0.date < end }
            .sorted { $0.date < $1.date }
    }
    func standings(force: Bool) async throws -> [NBAStanding] {
        try await NBAParse.standings(request("standings", version: "v2", force: force), sport: sport)
    }
    func stats(team: String, force: Bool) async throws -> [NBAStat] {
        let json = try await request("teams/\(team)/statistics", force: force)
        try NBAParse.require(json["team"]["id"].string == team)
        return try NBAParse.stats(json)
    }
    func leaders(team: String?, force: Bool) async throws -> NBALeaders {
        if let team {
            return try await LabParse.teamLeaders(request("teams/\(team)/athletes/statistics" + (sport == .mlb ? "?seasontype=2" : ""), force: force), team: team, sport: sport)
        }
        let limit = 20
        let route = "leaders?limit=\(limit)" + (team.map { "&team=\($0)" } ?? "")
        let leaders = try await NBAParse.leaders(request(route, version: "site/v3", force: force))
        if let team { try NBAParse.require(leaders.categories.flatMap(\.leaders).allSatisfy { $0.teamID == team }) }
        return leaders
    }
    func news(team: String, force: Bool) async throws -> [NBANewsItem] {
        try await NBAParse.news(request("news?team=\(team)&limit=30", force: force), team: team)
    }
    func seasonThreePointers(team: String, force: Bool) async throws -> NBALeaders {
        let json = try await request("teams/\(team)/athletes/statistics", force: force)
        return try NBAParse.seasonThreePointers(json, team: team)
    }
    func box(game: String, force: Bool) async throws -> NBABoxScore {
        let box = try await NBAParse.box(request("summary?event=\(game)", force: force))
        try NBAParse.require(box.game.id == game)
        return box
    }
}

nonisolated struct NBASocialPost: Codable, Identifiable, Sendable {
    let id: String
    let teamID: String
    let text: String
    let author: String
    let url: URL
    let published: Date
    let likes: Int?
    var handle: String = ""
    var quotedText: String? = nil
    var quotedAuthor: String? = nil
    var quotedHandle: String? = nil
    var avatar: String? = nil
    var media: String? = nil
}
nonisolated enum NBASocial {
    // Link-only builds keep the external-X behavior; the existing beta
    // snapshot flag also enables the inline X tab.
    #if HUB_X_TEAM_LINKS && !HUB_TESTFLIGHT_X_FEEDS
    static let opensTeamOnX = true
    #else
    static let opensTeamOnX = false
    #endif

    enum Mode: String { case recent, popular }
    /// A future approved adapter supplies posts. Missing metrics never become zero
    /// likes, and future-dated / out-of-window posts cannot enter the 24h ranking.
    static func select(_ posts: [NBASocialPost], team: String, mode: Mode, now: Date = .now) -> [NBASocialPost] {
        var unique: [String: NBASocialPost] = [:]
        for p in posts where p.teamID == team && p.published <= now && p.url.scheme == "https"
            && ["x.com", "www.x.com", "twitter.com", "www.twitter.com", "bsky.app", "www.bsky.app"].contains(p.url.host ?? "") {
            if let old = unique[p.id], (old.likes ?? -1) > (p.likes ?? -1) { continue }
            unique[p.id] = p
        }
        let rows = Array(unique.values)
        if mode == .recent { return rows.sorted { $0.published > $1.published } }
        return rows.filter { $0.published >= now.addingTimeInterval(-86400) && $0.likes != nil }
            .sorted { $0.likes == $1.likes ? $0.published > $1.published : ($0.likes ?? 0) > ($1.likes ?? 0) }
    }
    static func searchURL(team: NBATeam, recent: Bool) -> URL {
        var c = URLComponents(string: "https://x.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: "\"\(team.fullName)\""), URLQueryItem(name: "f", value: recent ? "live" : "top")]
        return c.url!
    }
}

nonisolated enum SocialFeedError: Error {
    case unsupportedSource
    case invalidSnapshot

    var message: String {
        switch self {
        case .unsupportedSource: "In-app X posts are unavailable for this team in this build."
        case .invalidSnapshot: "Couldn’t load this team’s X feed. Pull to retry."
        }
    }
}

/// Snapshot wire format stays separate from the source adapter and the UI model.
nonisolated struct NBASocialFeed: Codable, Sendable {
    nonisolated struct Post: Codable, Sendable {
        let id: String
        let text: String
        let url: URL
        let published: String
        let likes: Int?
        let author: String
        let handle: String
        let quotedText: String?
        let quotedAuthor: String?
        let quotedHandle: String?
        let avatar: String?
        let media: String?
        enum CodingKeys: String, CodingKey {
            case id, text, url, published, likes, author, handle, avatar, media
            case quotedText = "quoted_text", quotedAuthor = "quoted_author", quotedHandle = "quoted_handle"
        }
        var date: Date? { NBASocialFeed.parseDate(published) }
    }
    let generatedAt: String
    var sport: String? = nil
    var sourceURL: String? = nil
    let likesAsOf: String
    let sourceKind: String
    let teamID: String
    let recent: [Post]
    let popular: [Post]
    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at", likesAsOf = "likes_as_of", sourceKind = "source_kind"
        case teamID = "team_id", recent, popular, sport
        case sourceURL = "source_url"
    }
    static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
    static func permits(_ kind: String, labBuild: Bool) -> Bool {
        !["syndication-lab", "browser-lab"].contains(kind) || labBuild
    }
    var permitted: Bool {
        #if HUB_TESTFLIGHT_X_FEEDS || HUB_NBA_PROTOTYPE || (DEBUG && HUB_PRIVATE_X_FEEDS)
        Self.permits(sourceKind, labBuild: true)
        #else
        Self.permits(sourceKind, labBuild: false)
        #endif
    }
    var generatedDate: Date? { Self.parseDate(generatedAt) }
    var likesDate: Date? { Self.parseDate(likesAsOf) }
    func posts(mode: NBASocial.Mode, team: String) -> [NBASocialPost] {
        guard permitted, teamID == team else { return [] }
        let wirePosts = mode == .recent ? recent : popular
        return NBASocial.select(wirePosts.compactMap { post in
            guard let date = post.date else { return nil }
            return NBASocialPost(id: post.id, teamID: teamID, text: post.text, author: post.author,
                                 url: post.url, published: date, likes: post.likes,
                                 handle: post.handle, quotedText: post.quotedText, quotedAuthor: post.quotedAuthor,
                                 quotedHandle: post.quotedHandle, avatar: post.avatar, media: post.media)
        }, team: team, mode: mode)
    }
}

nonisolated struct NBASocialSnapshotProvider: Sendable {
    static let baseURL = "https://raw.githubusercontent.com/sfrancoe/hub-ball/lab-data/nba-x/data/nba"
    let api: APIClient
    init(api: APIClient = .shared) { self.api = api }
    static func snapshotURL(team: NBATeam) throws -> URL {
        try NBAParse.require(team.hasSocialSource && team.sport != .mlb)
        return try feedURL(team: team)
    }
    static func feedURL(team: NBATeam) throws -> URL {
        #if HUB_TESTFLIGHT_X_FEEDS
        guard let origin = HubStatsConfiguration.origin else { throw SocialFeedError.invalidSnapshot }
        let root = origin.appending(path: "x/data/" + team.sport.key)
        return root.appending(path: team.abbreviation).appending(path: "x-feed.json")
        #else
        return mirrorURL(team: team)
        #endif
    }
    static func mirrorURL(team: NBATeam) -> URL {
        URL(string: baseURL)!.deletingLastPathComponent().appending(path: team.sport.key)
            .appending(path: team.abbreviation).appending(path: "x-feed.json")
    }
    static func canUseMirror(after error: any Error) -> Bool {
        guard let error = error as? APIError, case let .http(status) = error else { return false }
        // Never fall back on access denial, throttling, cancellation or validation failure.
        return status == 404 || status == 410 || (500...599).contains(status)
    }
    @concurrent func snapshotData(at url: URL, team: NBATeam, force: Bool) async throws -> Data {
        let policy: URLRequest.CachePolicy = force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData
        do {
            return try await api.data(.url(url), cachePolicy: policy)
        } catch {
            #if HUB_TESTFLIGHT_X_FEEDS
            guard Self.canUseMirror(after: error) else { throw error }
            let mirror = Self.mirrorURL(team: team)
            guard url != mirror else { throw error }
            return try await api.data(.url(mirror), cachePolicy: .reloadRevalidatingCacheData)
            #else
            throw error
            #endif
        }
    }
    static func validate(_ feed: NBASocialFeed, team: NBATeam) throws {
        guard team.hasSocialSource, team.sport != .mlb, feed.teamID == team.id else { throw SocialFeedError.invalidSnapshot }
        // Team IDs overlap across sports; all published Lab feeds carry source identity.
        guard feed.sport == team.sport.key, feed.sourceURL == team.x?.listURL?.absoluteString else { throw SocialFeedError.invalidSnapshot }
        guard feed.permitted else { throw SocialFeedError.unsupportedSource }
    }
    @concurrent func feed(team: NBATeam, force: Bool) async throws -> NBASocialFeed {
        #if HUB_NBA_PROTOTYPE || (DEBUG && HUB_FOUR_SPORTS && targetEnvironment(simulator))
        if let fixture = ProcessInfo.processInfo.environment["NBA_UI_SOCIAL_FIXTURE"] {
            let feed = try JSONDecoder().decode(NBASocialFeed.self, from: Data(fixture.utf8))
            try Self.validate(feed, team: team)
            return feed
        }
        #endif
        let url = try Self.snapshotURL(team: team)
        let data = try await snapshotData(at: url, team: team, force: force)
        let feed = try JSONDecoder().decode(NBASocialFeed.self, from: data)
        try Self.validate(feed, team: team)
        return feed
    }
}
