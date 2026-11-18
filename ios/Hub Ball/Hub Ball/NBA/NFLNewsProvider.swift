import Foundation

/// BALLDONTLIE has no news endpoint. Official team RSS supplies original headlines.
nonisolated struct NFLNewsProvider: Sendable {
    static let hosts = ["ARI": "azcardinals.com", "ATL": "atlantafalcons.com", "BAL": "baltimoreravens.com",
        "BUF": "buffalobills.com", "CAR": "panthers.com", "CHI": "chicagobears.com", "CIN": "bengals.com",
        "CLE": "clevelandbrowns.com", "DAL": "dallascowboys.com", "DEN": "denverbroncos.com", "DET": "detroitlions.com",
        "GB": "packers.com", "HOU": "houstontexans.com", "IND": "colts.com", "JAX": "jaguars.com",
        "KC": "chiefs.com", "LAC": "chargers.com", "LAR": "therams.com", "LV": "raiders.com",
        "MIA": "miamidolphins.com", "MIN": "vikings.com", "NE": "patriots.com", "NO": "neworleanssaints.com",
        "NYG": "giants.com", "NYJ": "newyorkjets.com", "PHI": "philadelphiaeagles.com", "PIT": "steelers.com",
        "SEA": "seahawks.com", "SF": "49ers.com", "TB": "buccaneers.com", "TEN": "tennesseetitans.com", "WSH": "commanders.com"]
    let api: APIClient
    init(api: APIClient = .shared) { self.api = api }
    static func site(_ team: NBATeam) -> URL? { hosts[team.abbreviation].flatMap { URL(string: "https://www.\($0)") } }
    @concurrent func news(team: String, force: Bool) async throws -> [NBANewsItem] {
        guard let team = LabSport.nfl.team(team), let site = Self.site(team) else { throw BDLError.invalidResponse }
        let data = try await api.data(.url(site.appending(path: "rss/news")), cachePolicy: force ? .reloadIgnoringLocalCacheData : .reloadRevalidatingCacheData)
        return try Self.parse(data, team: team)
    }
    static func parse(_ data: Data, team: NBATeam) throws -> [NBANewsItem] {
        guard data.count <= 2_097_152, let host = hosts[team.abbreviation] else { throw BDLError.invalidResponse }
        let delegate = NFLRSSParser(host: host, source: team.fullName)
        let parser = XMLParser(data: data); parser.shouldResolveExternalEntities = false; parser.delegate = delegate
        guard parser.parse(), delegate.sawRSS else { throw BDLError.invalidResponse }
        return delegate.items.sorted { $0.date > $1.date }
    }
}

nonisolated final class NFLRSSParser: NSObject, XMLParserDelegate {
    let host: String, source: String
    var items: [NBANewsItem] = []
    var sawRSS = false
    private var inside = false, element = "", fields: [String: String] = [:], seen = Set<String>()
    init(host: String, source: String) { self.host = host; self.source = source }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        element = elementName
        if elementName == "rss" { sawRSS = true }
        if elementName == "item" { inside = true; fields = [:] }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { if inside { fields[element, default: ""] += string } }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { if let text = String(data: CDATABlock, encoding: .utf8), inside { fields[element, default: ""] += text } }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard elementName == "item" else { return }; inside = false
        let title = fields["title", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        let link = fields["link", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        let date = fields["pubDate", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        guard !title.isEmpty, let url = URL(string: link), ["http", "https"].contains(url.scheme),
              let actualHost = url.host, actualHost == host || actualHost.hasSuffix("." + host),
              let published = formatter.date(from: date), seen.insert(link).inserted else { return }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!; parts.scheme = "https"
        items.append(NBANewsItem(id: link, headline: LabNewsContent.text(title), source: source, date: published, url: parts.url!,
                                summary: LabNewsContent.text(fields["description", default: ""])))
    }
}
