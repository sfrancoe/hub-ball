import Foundation

/// App Store-compliant public Bluesky AppView adapter (zero auth, zero scraping, $0/month).
/// Discovers public team feeds via `app.bsky.unspecced.getPopularFeedGenerators` and reads
/// posts via `app.bsky.feed.getFeed`, projecting them into the shared `NBASocialFeed` model.
nonisolated struct BlueskySocialProvider: Sendable {
    static let sourceKind = "bluesky-public"
    private static let host = "https://public.api.bsky.app"
    private static let headers = [
        "User-Agent": "HubBall/2.0 (iOS)",
        "Accept": "application/json"
    ]
    private static let uriCache = BlueskyFeedURICache()

    let api: APIClient
    init(api: APIClient = .shared) { self.api = api }

    /// Optional hand-verified active community feed URIs for high-traffic or ambiguous teams.
    static let curatedFeeds: [String: String] = [
        "nba:2": "at://did:plc:4zhfmgwnmgp55qhldvadg6zi/app.bsky.feed.generator/aaabviq44utic",     // Boston Celtics
        "nfl:17": "at://did:plc:hlih6szezl4wxgugkoimreft/app.bsky.feed.generator/aaaf2e5wfcwqm",    // New England Patriots (beat writers & team)
        "nhl:1": "at://did:plc:dnne5gbk6yjt4ej7as4x3ikl/app.bsky.feed.generator/bruins",            // Boston Bruins
        "mlb:2": "at://did:plc:4zhfmgwnmgp55qhldvadg6zi/app.bsky.feed.generator/aaabvbbm3mfjq",     // Boston Red Sox
        "mlb:11": "at://did:plc:h2ecdkgdtrmkkpeiuzxlnmbt/app.bsky.feed.generator/athletics"         // Athletics
    ]

    static func searchGeneratorsURL(query: String, limit: Int = 12) -> URL? {
        var components = URLComponents(string: "\(host)/xrpc/app.bsky.unspecced.getPopularFeedGenerators")
        components?.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        return components?.url
    }

    static func feedURL(uri: String, limit: Int = 40) -> URL? {
        var components = URLComponents(string: "\(host)/xrpc/app.bsky.feed.getFeed")
        components?.queryItems = [
            URLQueryItem(name: "feed", value: uri),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        return components?.url
    }

    static func postWebURL(handle: String, atURI: String) -> URL? {
        let cleanHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHandle.isEmpty, atURI.hasPrefix("at://") else { return nil }
        let parts = atURI.split(separator: "/")
        guard parts.count >= 4, parts[parts.count - 2] == "app.bsky.feed.post" else { return nil }
        let rkey = String(parts.last!)
        guard !rkey.isEmpty else { return nil }
        return URL(string: "https://bsky.app/profile/\(cleanHandle)/post/\(rkey)")
    }

    /// Mascots that are common everyday English words and MUST appear with city, hashtag, or sport context.
    private static let commonWordMascots: Set<String> = [
        "bills", "patriots", "heat", "magic", "jazz", "nets", "jets", "bears", "stars",
        "kings", "wild", "blues", "reds", "giants", "angels", "athletics", "rays",
        "guardians", "browns", "dolphins", "panthers", "eagles", "lions", "rams",
        "saints", "titans", "flames", "sharks", "ducks", "lightning", "hurricanes",
        "devils", "senators", "suns", "spurs", "bucks", "bulls", "hawks", "thunder",
        "wolves", "rockets", "wizards", "tigers", "cubs", "twins", "pirates", "cardinals",
        "nationals", "rockies", "commanders", "raiders", "vikings", "chargers", "colts",
        "ravens", "falcons", "rangers", "penguins", "capitals", "predators", "avalanche"
    ]

    /// Queries to try when dynamically discovering a public Bluesky feed for a team.
    static func discoveryQueries(for team: NBATeam) -> [String] {
        var queries: [String] = []
        let full = team.fullName
        let mascot = team.name
        let sportTag = team.sport.rawValue
        let ambiguousMascots: Set<String> = [
            "Athletics", "Giants", "Cardinals", "Panthers", "Kings", "Jets", "Rangers", "Celtics", "Bills"
        ]
        if ambiguousMascots.contains(mascot) || commonWordMascots.contains(mascot.lowercased()) {
            queries.append(full)
            queries.append("\(mascot) \(sportTag)")
        } else {
            queries.append(full)
            queries.append(mascot)
        }
        return queries
    }

    /// Scores candidate feed generators and returns ranked sport-appropriate AT URIs (best first).
    static func rankedFeedURIs(from data: Data, for team: NBATeam) throws -> [String] {
        let response = try JSONDecoder().decode(BlueskyGeneratorResponse.self, from: data)
        let fullLower = team.fullName.lowercased()
        let mascotLower = team.name.lowercased()
        let cityLower = fullLower.replacingOccurrences(of: mascotLower, with: "").trimmingCharacters(in: .whitespaces)
        let sportKeywords = Self.sportKeywords(for: team.sport)
        let excludedKeywords = Self.excludedKeywords(for: team)

        var candidates: [(uri: String, score: Int)] = []
        for gen in response.feeds {
            let title = gen.displayName.lowercased()
            let desc = (gen.description ?? "").lowercased()
            let combined = title + " " + desc

            if excludedKeywords.contains(where: { combined.contains($0) }) { continue }

            var score = 0
            if title == mascotLower || title == "#\(mascotLower)" || title == fullLower { score += 50 }
            else if title.contains(fullLower) { score += 45 }
            else if title.contains(mascotLower) { score += 30 }
            else if desc.contains(fullLower) { score += 20 }
            else { continue }

            if !cityLower.isEmpty && combined.contains(cityLower) { score += 18 }
            if sportKeywords.contains(where: { combined.contains($0) }) { score += 22 }
            if commonWordMascots.contains(mascotLower) {
                let hasContext = (!cityLower.isEmpty && combined.contains(cityLower))
                    || sportKeywords.contains(where: { combined.contains($0) })
                    || combined.contains("\(mascotLower)mafia")
                    || combined.contains("go \(mascotLower)")
                if !hasContext { continue }
            }
            if team.sport == .mlb && team.name == "Athletics" && !sportKeywords.contains(where: { combined.contains($0) }) && !combined.contains("oakland") && !combined.contains("sacramento") {
                continue
            }

            // Favor active community feeds (capped so popularity never overrides relevance)
            score += min(gen.likeCount ?? 0, 25)
            candidates.append((gen.uri, score))
        }
        return candidates.sorted { $0.score > $1.score }.map(\.uri)
    }

    static func selectBestFeedURI(from data: Data, for team: NBATeam) throws -> String? {
        try rankedFeedURIs(from: data, for: team).first
    }

    /// Parses an `app.bsky.feed.getFeed` JSON payload into a validated `NBASocialFeed`.
    static func parseFeed(_ data: Data, team: NBATeam, feedURI: String, now: Date = .now) throws -> NBASocialFeed {
        let response = try JSONDecoder().decode(BlueskyFeedResponse.self, from: data)
        let excluded = Self.excludedKeywords(for: team)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let stamp = iso.string(from: now)

        var seenText: Set<String> = []
        var wirePosts: [NBASocialFeed.Post] = []

        for item in response.feed {
            let p = item.post
            let rawText = (p.record?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (p.author.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let authorName = displayName.isEmpty ? p.author.handle : displayName
            guard !rawText.isEmpty,
                  !Self.isLowSignal(rawText, author: authorName, handle: p.author.handle, excluded: excluded) else { continue }
            guard let url = postWebURL(handle: p.author.handle, atURI: p.uri) else { continue }

            let publishedStr = p.record?.createdAt ?? p.indexedAt ?? stamp
            guard let publishedDate = NBASocialFeed.parseDate(publishedStr), publishedDate <= now.addingTimeInterval(120) else { continue }

            let dedupeKey = rawText.lowercased()
            guard seenText.insert(dedupeKey).inserted else { continue }

            let mediaThumb = p.embed?.firstImageURL
            let quote = p.embed?.quotedPost
            guard Self.matchesTeamOrSport(text: rawText, quote: quote?.text, author: authorName, handle: p.author.handle, team: team) else { continue }

            wirePosts.append(NBASocialFeed.Post(
                id: p.cid,
                text: rawText,
                url: url,
                published: publishedStr,
                likes: p.likeCount,
                author: authorName,
                handle: p.author.handle,
                quotedText: quote?.text,
                quotedAuthor: quote?.author,
                quotedHandle: quote?.handle,
                avatar: p.author.avatar,
                media: mediaThumb
            ))
        }

        let recent = wirePosts.sorted {
            (NBASocialFeed.parseDate($0.published) ?? .distantPast) > (NBASocialFeed.parseDate($1.published) ?? .distantPast)
        }
        let cutoff = now.addingTimeInterval(-86_400)
        let popular = recent
            .filter { (NBASocialFeed.parseDate($0.published) ?? .distantPast) >= cutoff && $0.likes != nil }
            .sorted {
                let lhs = $0.likes ?? 0, rhs = $1.likes ?? 0
                if lhs != rhs { return lhs > rhs }
                return (NBASocialFeed.parseDate($0.published) ?? .distantPast) > (NBASocialFeed.parseDate($1.published) ?? .distantPast)
            }

        return NBASocialFeed(
            generatedAt: stamp,
            sport: team.sport.key,
            sourceURL: feedURI,
            likesAsOf: stamp,
            sourceKind: Self.sourceKind,
            teamID: team.id,
            recent: Array(recent.prefix(35)),
            popular: Array(popular.prefix(35))
        )
    }

    @concurrent func feed(team: NBATeam, force: Bool) async throws -> NBASocialFeed {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = ProcessInfo.processInfo.environment["NBA_UI_SOCIAL_FIXTURE"] {
            return try JSONDecoder().decode(NBASocialFeed.self, from: Data(fixture.utf8))
        }
        #endif

        let policy: URLRequest.CachePolicy = force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData
        let cacheKey = "\(team.sport.key):\(team.id)"

        var candidateURIs: [String] = []
        if let pinned = Self.curatedFeeds[cacheKey] { candidateURIs.append(pinned) }
        else if let cached = await Self.uriCache.get(cacheKey) { candidateURIs.append(cached) }
        else {
            for query in Self.discoveryQueries(for: team) {
                guard let url = Self.searchGeneratorsURL(query: query) else { continue }
                if let data = try? await api.data(.url(url), cachePolicy: .reloadRevalidatingCacheData, headers: Self.headers),
                   let found = try? Self.rankedFeedURIs(from: data, for: team) {
                    for uri in found where !candidateURIs.contains(uri) { candidateURIs.append(uri) }
                }
                if candidateURIs.count >= 3 { break }
            }
        }

        var fallbackFeed: NBASocialFeed?
        let freshnessCutoff = Date.now.addingTimeInterval(-14 * 86_400)
        for uri in candidateURIs.prefix(3) {
            guard let url = Self.feedURL(uri: uri) else { continue }
            guard let data = try? await api.data(.url(url), cachePolicy: policy, headers: Self.headers),
                  let parsed = try? Self.parseFeed(data, team: team, feedURI: uri) else { continue }
            if fallbackFeed == nil || parsed.recent.count > fallbackFeed!.recent.count { fallbackFeed = parsed }
            let newest = parsed.recent.first?.date ?? .distantPast
            if !parsed.recent.isEmpty && newest >= freshnessCutoff {
                await Self.uriCache.set(cacheKey, uri: uri)
                return parsed
            }
        }

        if let fallbackFeed { return fallbackFeed }
        let nowStamp = ISO8601DateFormatter().string(from: .now)
        return NBASocialFeed(
            generatedAt: nowStamp, sport: team.sport.key, sourceURL: nil,
            likesAsOf: nowStamp, sourceKind: Self.sourceKind, teamID: team.id,
            recent: [], popular: []
        )
    }

    // MARK: - Relevance & Spam Filtering

    private static func isLowSignal(_ text: String, author: String, handle: String, excluded: [String]) -> Bool {
        let lower = text.lowercased()
        let authorLower = (author + " " + handle).lowercased()
        if authorLower.contains("bluesky feed creator") || lower.contains("created using the free version of bluesky feed creator") {
            return true
        }
        if excluded.contains(where: { lower.contains($0) }) { return true }
        // Strip hashtags and check if any real prose remains (drops pure "#CelticStickers" spam).
        let stripped = text
            .split(whereSeparator: \.isWhitespace)
            .filter { !$0.hasPrefix("#") }
            .joined(separator: " ")
        return stripped.count < 8
    }

    private static func matchesTeamOrSport(text: String, quote: String?, author: String, handle: String, team: NBATeam) -> Bool {
        let blob = [text, quote ?? "", author, handle].joined(separator: " ").lowercased()
        let mascot = team.name.lowercased()
        let full = team.fullName.lowercased()
        let city = full.replacingOccurrences(of: mascot, with: "").trimmingCharacters(in: .whitespaces)
        let sportTerms = sportKeywords(for: team.sport)
        let generalSportsTerms = [
            "game", "win", "loss", "season", "playoff", "coach", "roster", "draft",
            "trade", "injury", "score", "defense", "offense", "stadium", "arena",
            "gameday", "go \(mascot)", "#go\(mascot.replacingOccurrences(of: " ", with: ""))",
            "#\(mascot.replacingOccurrences(of: " ", with: ""))",
            "\(mascot)mafia", "vs ", "vs.", "beat ", "defeat"
        ]

        // Strong unambiguous team identifiers (never need extra disambiguation)
        var strongAliases = [full, "#\(mascot.replacingOccurrences(of: " ", with: ""))", "go \(mascot)"]
        if mascot == "patriots" { strongAliases += ["gopats", "nepatriots", "gillette", "foxborough", "drake maye", "vrabel"] }
        if mascot == "bills" { strongAliases += ["billsmafia", "gobills", "josh allen", "highmark", "orchard park"] }
        if mascot == "celtics" { strongAliases += ["td garden", "tatum", "jaylen brown", "mazzulla", "pritchard"] }
        if mascot == "bruins" { strongAliases += ["nhlbruins", "pastrnak", "swayman", "mcavoy", "td garden"] }
        if mascot == "red sox" { strongAliases += ["redsox", "fenway"] }

        if strongAliases.contains(where: { blob.contains($0) }) {
            return true
        }

        // Bare mascot match (or abbreviation hashtag)
        var bareAliases = [mascot]
        if team.abbreviation.count >= 2 { bareAliases.append("#\(team.abbreviation.lowercased())") }
        if mascot == "patriots" { bareAliases.append("pats") }
        if mascot == "red sox" { bareAliases.append("sox") }

        if bareAliases.contains(where: { blob.contains($0) }) {
            if commonWordMascots.contains(mascot) {
                let hasCity = !city.isEmpty && blob.contains(city)
                let hasSport = sportTerms.contains(where: { blob.contains($0) })
                    || generalSportsTerms.contains(where: { blob.contains($0) })
                return hasCity || hasSport
            }
            return true
        }
        if !city.isEmpty && blob.contains(city) && sportTerms.contains(where: { blob.contains($0) }) {
            return true
        }
        return false
    }

    private static func sportKeywords(for sport: LabSport) -> [String] {
        switch sport {
        case .mlb: ["mlb", "baseball", "ballpark", "inning", "pitcher", "homer", "world series"]
        case .nba: ["nba", "basketball", "hoops", "dunk", "three-pointer", "playoffs", "court"]
        case .nfl: ["nfl", "football", "touchdown", "quarterback", "super bowl", "gridiron"]
        case .nhl: ["nhl", "hockey", "puck", "stanley cup", "goalie", "ice", "bruins"]
        }
    }

    private static func excludedKeywords(for team: NBATeam) -> [String] {
        var terms = ["celticstickers", "celticfc", "celtic fc", "glasgow", "parkhead", "spfl", "premiership"]
        switch (team.sport, team.name) {
        case (.nba, "Celtics"):
            terms += ["spl", "rangers fc", "scottish", "hoops fc", "ibrox"]
        case (.mlb, "Athletics"):
            terms += ["athletic director", "ncaa", "college athletics", "university athletics", "huskers", "track and field"]
        case (.nfl, "Giants"):
            terms += ["sfgiants", "san francisco giants", "mlb", "oracle park", "baseball"]
        case (.mlb, "Giants"):
            terms += ["nygiants", "new york giants", "nfl", "metlife", "quarterback"]
        case (.nfl, "Cardinals"):
            terms += ["stlcards", "st. louis cardinals", "mlb", "busch stadium", "baseball"]
        case (.mlb, "Cardinals"):
            terms += ["azcardinals", "arizona cardinals", "nfl", "quarterback"]
        case (.nfl, "Panthers"):
            terms += ["nhl", "hockey", "florida panthers", "stanley cup"]
        case (.nhl, "Panthers"):
            terms += ["nfl", "carolina panthers", "touchdown", "quarterback"]
        case (.nba, "Kings"):
            terms += ["nhl", "hockey", "la kings", "los angeles kings", "stanley cup"]
        case (.nhl, "Kings"):
            terms += ["nba", "sacramento kings", "basketball"]
        case (.nfl, "Jets"):
            terms += ["nhl", "hockey", "winnipeg jets"]
        case (.nhl, "Jets"):
            terms += ["nfl", "new york jets", "nyjets", "quarterback"]
        case (.mlb, "Rangers"):
            terms += ["nhl", "hockey", "nyr", "new york rangers", "msg"]
        case (.nhl, "Rangers"):
            terms += ["mlb", "texas rangers", "baseball"]
        default:
            break
        }
        return terms
    }
}

// MARK: - Feed URI Actor Cache

private actor BlueskyFeedURICache {
    private var entries: [String: (uri: String, storedAt: Date)] = [:]
    private let ttl: TimeInterval = 12 * 3600

    func get(_ key: String, now: Date = .now) -> String? {
        guard let entry = entries[key], now.timeIntervalSince(entry.storedAt) < ttl else { return nil }
        return entry.uri
    }

    func set(_ key: String, uri: String, now: Date = .now) {
        entries[key] = (uri, now)
    }
}

// MARK: - AT Protocol Wire Models

private nonisolated struct BlueskyGeneratorResponse: Decodable, Sendable {
    struct Generator: Decodable, Sendable {
        let uri: String
        let displayName: String
        let description: String?
        let likeCount: Int?
    }
    let feeds: [Generator]
}

private nonisolated struct BlueskyFeedResponse: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        let post: PostView
    }
    struct PostView: Decodable, Sendable {
        let uri: String
        let cid: String
        let author: Author
        let record: Record?
        let embed: Embed?
        let likeCount: Int?
        let indexedAt: String?
    }
    struct Author: Decodable, Sendable {
        let handle: String
        let displayName: String?
        let avatar: String?
    }
    struct Record: Decodable, Sendable {
        let text: String?
        let createdAt: String?
    }
    struct Image: Decodable, Sendable {
        let thumb: String?
        let fullsize: String?
    }
    struct Media: Decodable, Sendable {
        let images: [Image]?
        let thumbnail: String?
    }
    struct QuotedRecord: Decodable, Sendable {
        let author: Author?
        let value: Record?
        let record: BoxedQuote?
    }
    final class BoxedQuote: Decodable, Sendable {
        let author: Author?
        let value: Record?
    }
    struct Embed: Decodable, Sendable {
        let images: [Image]?
        let thumbnail: String?
        let media: Media?
        let record: QuotedRecord?

        var firstImageURL: String? {
            images?.first?.thumb
                ?? images?.first?.fullsize
                ?? media?.images?.first?.thumb
                ?? media?.images?.first?.fullsize
                ?? thumbnail
                ?? media?.thumbnail
        }

        var quotedPost: (text: String, author: String, handle: String)? {
            let targetAuthor = record?.author ?? record?.record?.author
            let targetValue = record?.value ?? record?.record?.value
            guard let raw = targetValue?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            let handle = targetAuthor?.handle ?? ""
            let display = (targetAuthor?.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (raw, display.isEmpty ? handle : display, handle)
        }
    }
    let feed: [Item]
}
