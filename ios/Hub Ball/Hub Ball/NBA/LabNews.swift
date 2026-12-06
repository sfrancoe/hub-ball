import Foundation

nonisolated struct LabNewsConfiguration: Codable, Sendable {
    let teamName: String
    let terms: [String]
    let query: String?
    let sources: [NBANewspaperSource]

    static let all: [String: LabNewsConfiguration] = {
        guard let url = Bundle.main.url(forResource: "lab-news-sources", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode([String: LabNewsConfiguration].self, from: data) else { return [:] }
        return result
    }()
    static func configuration(for team: NBATeam) -> Self? { all["\(team.sport.key):\(team.id)"] }

    func matches(_ text: String) -> Bool {
        let text = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        // In French, “Canadiens” also means Canadian people. Require hockey context.
        if teamName == "Montréal Canadiens", text.contains("canadiens"),
           !["hockey", "nhl", "lnh", "montreal", "canadien/", "canadiens/", "habs"].contains(where: text.contains) {
            return false
        }
        // “Athletics” collides with college/high-school athletic departments. Require baseball context.
        if teamName == "Athletics" {
            let excluded = ["athletic director", "ncaa", "college", "university", "high school",
                            "sac state", "sacramento state", "uc davis", "hornet", "aggies",
                            "stanford", "cal bears", "pac-12", "big sky", "track and field"]
            if excluded.contains(where: text.contains) { return false }
            let baseballContext = ["mlb", "baseball", "oakland", "las vegas", "sutter health", "a's",
                                   "kotsay", "pitcher", "inning", "homer", "home run", "spring training",
                                   "ballpark", "trade", "free agent", "draft", "opener", "series",
                                   "roster", "lineup", "bullpen", "/mlb/", "/athletics"]
            if !baseballContext.contains(where: text.contains) { return false }
        }
        return terms.contains { term in
            let term = term.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            return text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: term) + "\\b", options: .regularExpression) != nil
        }
    }
}

@MainActor final class LabPressSection: Identifiable {
    let source: NBANewspaperSource
    let section: NBASection<[NBANewsItem]>
    var id: String { source.key }
    init(team: NBATeam, source: NBANewspaperSource, directory: URL? = nil) {
        self.source = source
        section = NBASection(key: "press-v1-\(team.sport.key)-\(team.id)-\(source.key)", directory: directory)
    }
}

/// Public RSS discovery only. No article bodies, credentials or paywall workarounds.
nonisolated struct LabPressProvider: Sendable {
    let api: APIClient
    init(api: APIClient = .shared) { self.api = api }

    @concurrent func news(team: NBATeam, force: Bool) async throws -> [NBANewsItem] {
        #if DEBUG && (HUB_NBA_PROTOTYPE || (HUB_FOUR_SPORTS && targetEnvironment(simulator)))
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1" {
            let environment = ProcessInfo.processInfo.environment
            if let fixture = environment["LAB_UI_NEWS_FIXTURE"] {
                return try NBAParse.news(NBAParse.json(Data(fixture.utf8)), team: team.id)
            }
            if team.sport == .mlb, let fixture = environment["MLB_UI_NEWS_FIXTURE"] {
                return try MLBNewsProvider.parse(Data(fixture.utf8), team: team)
            }
            if team.sport == .nhl, let fixture = environment["NHL_UI_NEWS_FIXTURE"] {
                return try NBAParse.news(NBAParse.json(Data(fixture.utf8)), team: team.id)
            }
            return []
        }
        #endif
        if team.sport == .mlb, let stories = try? await MLBNewsProvider(api: api).news(team: team.id, force: force), !stories.isEmpty {
            return stories
        }
        if team.sport == .nfl, let stories = try? await NFLNewsProvider(api: api).news(team: team.id, force: force), !stories.isEmpty {
            return stories
        }
        return try await nationalRSS(team: team, force: force)
    }

    static func nationalSearchURL(team: NBATeam) -> URL {
        var url = URLComponents(string: "https://news.google.com/rss/search")!
        let query = team.sport == .mlb && team.name == "Athletics"
            ? "\"Athletics\" MLB baseball"
            : "\"\(team.fullName)\" \(team.sport.rawValue)"
        url.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "hl", value: "en-US"),
            URLQueryItem(name: "gl", value: "US"),
            URLQueryItem(name: "ceid", value: "US:en")
        ]
        return url.url!
    }

    @concurrent func nationalRSS(team: NBATeam, force: Bool) async throws -> [NBANewsItem] {
        let data = try await api.data(
            .url(Self.nationalSearchURL(team: team)),
            cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData
        )
        return try Self.parseNationalRSS(data, team: team)
    }

    static func parseNationalRSS(_ data: Data, team: NBATeam) throws -> [NBANewsItem] {
        guard data.count <= 2_097_152 else { throw URLError(.dataLengthExceedsMaximum) }
        let delegate = LabNationalRSSParser(team: team, configuration: LabNewsConfiguration.configuration(for: team))
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.sawRSS else { throw URLError(.cannotParseResponse) }
        return LabNewsContent.curate(delegate.items)
    }

    static func searchURL(configuration: LabNewsConfiguration, source: NBANewspaperSource, google: Bool) -> URL {
        var url = URLComponents(string: google ? "https://news.google.com/rss/search" : "https://www.bing.com/news/search")!
        url.queryItems = [URLQueryItem(name: "q", value: "\(configuration.query ?? "\"\(configuration.teamName)\"") site:\(source.key)")]
        url.queryItems! += google
            ? [URLQueryItem(name: "hl", value: "en-US"), URLQueryItem(name: "gl", value: "US"), URLQueryItem(name: "ceid", value: "US:en")]
            : [URLQueryItem(name: "format", value: "rss"), URLQueryItem(name: "sortby", value: "date")]
        return url.url!
    }

    @concurrent func feed(configuration: LabNewsConfiguration, source: NBANewspaperSource, force: Bool) async throws -> [NBANewsItem] {
        #if DEBUG && (HUB_NBA_PROTOTYPE || (HUB_FOUR_SPORTS && targetEnvironment(simulator)))
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1" {
            let xml = ProcessInfo.processInfo.environment["LAB_UI_PRESS_FIXTURE"] ?? "<rss><channel/></rss>"
            return try Self.parse(Data(xml.utf8), configuration: configuration, source: source)
        }
        #endif
        // Keep direct links and supplement a sparse index with verified headlines from the same publisher.
        var stories: [NBANewsItem] = []
        for google in [false, true] {
            do {
                let data = try await api.data(.url(Self.searchURL(configuration: configuration, source: source, google: google)),
                    cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
                let articles = try Self.parse(data, configuration: configuration, source: source)
                let existingTitles = Set(stories.map { $0.headline.lowercased() })
                stories = LabNewsContent.curate(stories + articles.filter { !existingTitles.contains($0.headline.lowercased()) })
                if stories.count >= 10 { return stories }
            } catch {
                if APIError.isCancellation(error) { throw APIError.cancelled }
                if google && stories.isEmpty { throw error }
            }
        }
        if !stories.isEmpty { return stories }
        // Do not replace previously verified stories with an empty search-index response.
        throw URLError(.resourceUnavailable)
    }

    static func parse(_ data: Data, configuration: LabNewsConfiguration, source: NBANewspaperSource) throws -> [NBANewsItem] {
        guard data.count <= 2_097_152 else { throw URLError(.dataLengthExceedsMaximum) }
        let delegate = LabPressRSSParser(configuration: configuration, source: source)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.sawRSS else { throw URLError(.cannotParseResponse) }
        return LabNewsContent.curate(delegate.items)
    }
}

nonisolated enum LabNewsContent {
    static func publication(_ value: String, rss: Bool = false) -> (date: Date, dayOnly: Bool)? {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.count == 10 {
            let day = ISO8601DateFormatter()
            day.formatOptions = [.withFullDate]
            day.timeZone = .gmt
            guard let date = day.date(from: raw), day.string(from: date) == raw else { return nil }
            return (date, true)
        }
        if rss {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
            if let date = formatter.date(from: raw) { return (date, false) }
        }
        return NBAParse.date(raw).map { ($0, false) }
    }

    static func text(_ value: String) -> String {
        var text = value.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        for (entity, replacement) in [("&nbsp;", " "), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"),
                                      ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&"), ("&rsquo;", "’"), ("&lsquo;", "‘"),
                                      ("&ldquo;", "“"), ("&rdquo;", "”"), ("&mdash;", "—"), ("&ndash;", "–")] {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        if let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                guard let range = Range(match.range(at: 1), in: text), let whole = Range(match.range, in: text) else { continue }
                let code = String(text[range])
                let number = code.hasPrefix("x") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
                if let number, let scalar = UnicodeScalar(number) { text.replaceSubrange(whole, with: String(scalar)) }
            }
        }
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func host(_ url: URL) -> String { (url.host ?? "").lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) }
    static func belongs(_ url: URL, to host: String) -> Bool { Self.host(url) == host || Self.host(url).hasSuffix("." + host) }
    static func identity(_ url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.fragment = nil
        parts.queryItems = parts.queryItems?.filter { !$0.name.hasPrefix("utm_") && !["fbclid", "gclid"].contains($0.name) }
        if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
        return parts.string ?? url.absoluteString
    }
    static func curate(_ articles: [NBANewsItem], now: Date = .now) -> [NBANewsItem] {
        var urls = Set<String>(), titles = Set<String>()
        return Array(articles.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }.filter {
            guard $0.date <= now.addingTimeInterval(3600), $0.date >= now.addingTimeInterval(-30 * 86400) else { return false }
            let title = text($0.headline).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard !urls.contains(identity($0.url)), !titles.contains(title) else { return false }
            urls.insert(identity($0.url)); titles.insert(title)
            return true
        }.prefix(40))
    }
}

nonisolated private final class LabPressRSSParser: NSObject, XMLParserDelegate {
    let configuration: LabNewsConfiguration
    let source: NBANewspaperSource
    var items: [NBANewsItem] = []
    var sawRSS = false
    private var inside = false, element = "", fields: [String: String] = [:], sourceURL: URL?
    init(configuration: LabNewsConfiguration, source: NBANewspaperSource) { self.configuration = configuration; self.source = source }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        element = name
        if name == "rss" { sawRSS = true }
        if name == "item" { inside = true; fields = [:]; sourceURL = nil }
        if inside, name == "source" { sourceURL = attributes["url"].flatMap(URL.safeWeb) }
    }
    func parser(_ parser: XMLParser, foundCharacters text: String) { if inside { fields[element, default: ""] += text } }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { if let text = String(data: data, encoding: .utf8), inside { fields[element, default: ""] += text } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard name == "item" else { return }
        inside = false
        guard var url = URL.safeWeb(fields["link", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        if LabNewsContent.belongs(url, to: "bing.com"), url.path == "/news/apiclick.aspx" {
            guard let destination = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
                  let direct = URL.safeWeb(destination) else { return }
            url = direct
        }
        let google = url.host == "news.google.com" && url.path.hasPrefix("/rss/articles/")
        if google {
            guard let sourceURL, LabNewsContent.belongs(sourceURL, to: source.key) else { return }
        } else {
            guard LabNewsContent.belongs(url, to: source.key) else { return }
        }
        var title = LabNewsContent.text(fields["title", default: ""])
        let suffix = " - " + fields["source", default: ""]
        if google, title.hasSuffix(suffix) { title = String(title.dropLast(suffix.count)) }
        // Google RSS descriptions repeat the title and masthead; they are not summaries.
        let summary = google ? "" : LabNewsContent.text(fields["description", default: ""])
        guard !title.isEmpty, configuration.matches(title + " " + summary + " " + (google ? "" : url.path)) else { return }
        guard let published = LabNewsContent.publication(fields["pubDate", default: ""], rss: true) else { return }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.scheme = "https"
        guard let secure = parts.url else { return }
        items.append(NBANewsItem(id: LabNewsContent.identity(secure), headline: title, source: source.name, date: published.date, url: secure,
                                 summary: summary, publicationDateOnly: published.dayOnly))
    }
}

nonisolated private final class LabNationalRSSParser: NSObject, XMLParserDelegate {
    let team: NBATeam
    let configuration: LabNewsConfiguration?
    var items: [NBANewsItem] = []
    var sawRSS = false
    private var inside = false, element = "", fields: [String: String] = [:]
    init(team: NBATeam, configuration: LabNewsConfiguration?) { self.team = team; self.configuration = configuration }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        element = name
        if name == "rss" { sawRSS = true }
        if name == "item" { inside = true; fields = [:] }
    }
    func parser(_ parser: XMLParser, foundCharacters text: String) { if inside { fields[element, default: ""] += text } }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { if let text = String(data: data, encoding: .utf8), inside { fields[element, default: ""] += text } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard name == "item" else { return }
        inside = false
        guard let url = URL.safeWeb(fields["link", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        let publisher = LabNewsContent.text(fields["source", default: ""])
        var title = LabNewsContent.text(fields["title", default: ""])
        if !publisher.isEmpty {
            let suffix = " - " + publisher
            if title.hasSuffix(suffix) { title = String(title.dropLast(suffix.count)) }
        }
        guard !title.isEmpty else { return }
        if let configuration, !configuration.matches(title + " " + team.sport.rawValue) { return }
        guard let published = LabNewsContent.publication(fields["pubDate", default: ""], rss: true) else { return }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.scheme = "https"
        guard let secure = parts.url else { return }
        items.append(NBANewsItem(
            id: LabNewsContent.identity(secure),
            headline: title,
            source: publisher.isEmpty ? "\(team.sport.rawValue) News" : publisher,
            date: published.date,
            url: secure,
            summary: "",
            publicationDateOnly: published.dayOnly
        ))
    }
}
