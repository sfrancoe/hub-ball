import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct LabNewsTests {
    private var configuration: LabNewsConfiguration { LabNewsConfiguration.configuration(for: .boston)! }
    private var source: NBANewspaperSource { configuration.sources.first { $0.key == "bostonglobe.com" }! }
    private func rss(_ items: String) -> Data { Data("<rss><channel>\(items)</channel></rss>".utf8) }
    private func item(title: String = "Celtics prepare for tonight", url: String = "https://www.bostonglobe.com/sports/celtics/story", summary: String = "Original &amp;amp; unaltered excerpt.", source: String = "", date: Date = .now) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return "<item><title>\(title)</title><link>\(url)</link><description>\(summary)</description><pubDate>\(formatter.string(from: date))</pubDate>\(source)</item>"
    }
    @Test func everyTeamUsesExactlyItsSpreadsheetSources() {
        #expect(LabNewsConfiguration.all.count == 124)
        #expect(LabNewsConfiguration.all.values.reduce(0) { $0 + $1.sources.count } == 233)
        for sport in LabSport.allCases {
            for team in sport.teams {
                #expect(LabNewsConfiguration.configuration(for: team)?.sources.isEmpty == false)
            }
        }
        #expect(Set(configuration.sources.map(\.key)) == ["bostonherald.com", "bostonglobe.com"])
        #expect(LabNewsConfiguration.configuration(for: LabSport.nfl.defaultTeam)?.teamName == "New England Patriots")
        #expect(LabNewsConfiguration.configuration(for: LabSport.nhl.defaultTeam)?.teamName == "Boston Bruins")
    }
    @Test func rejectsOtherPublishersUnrelatedStoriesUnsafeURLsAndOldItems() throws {
        let xml = rss(item() + item(title: "Boston restaurants open", url: "https://www.bostonglobe.com/business/food")
            + item(url: "https://bostonglobe.com.evil.example/celtics") + item(url: "javascript:alert(1)")
            + item(url: "https://www.bostonglobe.com/celtics/old", date: Date().addingTimeInterval(-31 * 86400))
            + item(url: "https://www.bostonglobe.com/celtics/future", date: Date().addingTimeInterval(86400)))
        let articles = try LabPressProvider.parse(xml, configuration: configuration, source: source)
        #expect(articles.count == 1)
        #expect(articles.first?.summary == "Original & unaltered excerpt.")
    }
    @Test func unwrapsBingAndRemovesTrackingDuplicates() throws {
        let link = "http://www.bing.com/news/apiclick.aspx?url=https%3A%2F%2Fwww.bostonglobe.com%2Fsports%2Fceltics%2Fstory%3Futm_source%3Dbing"
        let articles = try LabPressProvider.parse(rss(item(url: link) + item()), configuration: configuration, source: source)
        #expect(articles.count == 1)
        #expect(articles.first?.url.host == "www.bostonglobe.com")
    }
    @Test func googleFallbackValidatesPublisherAndDoesNotInventSummary() throws {
        let valid = item(title: "Celtics prepare - The Boston Globe", url: "https://news.google.com/rss/articles/abc",
                         summary: "&lt;a&gt;Repeated title&lt;/a&gt;", source: "<source url=\"https://www.bostonglobe.com\">The Boston Globe</source>")
        let invalid = valid.replacingOccurrences(of: "url=\"https://www.bostonglobe.com\"", with: "url=\"https://other.example\"")
        let articles = try LabPressProvider.parse(rss(valid + invalid), configuration: configuration, source: source)
        #expect(articles.count == 1)
        #expect(articles.first?.headline == "Celtics prepare")
        #expect(articles.first?.summary == "")
    }
    @Test func summariesDecodeForESPNAndOfficialRSS() throws {
        let json = Data("""
        {"articles":[{"id":"1","headline":"Original headline","description":"Original &amp; summary","published":"2026-11-11T12:00:00Z","categories":[{"teamId":2}],"links":{"web":{"href":"https://www.espn.com/story/1"}}}]}
        """.utf8)
        #expect(try NBAParse.news(NBAParse.json(json), team: "2").first?.summary == "Original & summary")
        let xml = rss(item(url: "https://www.mlb.com/redsox/news/1"))
        #expect(try MLBNewsProvider.parse(xml, team: LabSport.mlb.defaultTeam).first?.summary == "Original & unaltered excerpt.")
    }
    @Test func fallbackAndForceRefreshUseInjectedTransport() async throws {
        let urlSessionConfig = URLSessionConfiguration.ephemeral
        urlSessionConfig.protocolClasses = [LabNewsProbe.self]
        let urlSession = URLSession(configuration: urlSessionConfig)
        defer { urlSession.invalidateAndCancel() }
        LabNewsProbe.reset(rss(item()))
        let provider = LabPressProvider(api: APIClient(session: urlSession))
        let result = try await provider.feed(configuration: configuration, source: source, force: true)
        #expect(result.count == 1)
        #expect(LabNewsProbe.requests.map { $0.url?.host } == ["www.bing.com", "news.google.com"])
        #expect(LabNewsProbe.requests.allSatisfy { $0.cachePolicy == .reloadIgnoringLocalCacheData })
    }
    @Test @MainActor func cacheAndErrorsStayIndependentAcrossTeamsAndSources() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let boston = LabPressSection(team: .boston, source: source, directory: directory)
        let mlb = LabPressSection(team: LabSport.mlb.defaultTeam, source: source, directory: directory)
        let stories = try LabPressProvider.parse(rss(item()), configuration: configuration, source: source)
        #expect(await boston.section.load { stories })
        await mlb.section.restore()
        #expect(mlb.section.value == nil)
        #expect(await boston.section.load { throw URLError(.notConnectedToInternet) } == false)
        #expect(boston.section.value?.count == 1)
        #expect(boston.section.error != nil)
        #expect(mlb.section.error == nil)
        let restored = LabPressSection(team: .boston, source: source, directory: directory)
        await restored.section.restore()
        #expect(restored.section.value?.first?.summary == stories.first?.summary)
        #expect(restored.section.savedSnapshot)
    }
    @Test func malformedFeedFailsAndEntitiesAreReadable() throws {
        #expect(throws: (any Error).self) { try LabPressProvider.parse(Data("<html>Blocked</html>".utf8), configuration: configuration, source: source) }
        #expect(LabNewsContent.text("<p>A &#x2014; B &amp; C&#39;s</p>") == "A — B & C's")
    }
    @Test func localAliasesDoNotConfuseCanadianPeopleWithHockey() throws {
        let tampa = try #require(LabNewsConfiguration.all["nfl:27"])
        #expect(tampa.matches("Bucs prepare for their next game"))
        let ottawa = try #require(LabNewsConfiguration.all["nhl:14"])
        #expect(ottawa.matches("Les Sénateurs battent les Capitals"))
        let montreal = try #require(LabNewsConfiguration.all["nhl:10"])
        #expect(!montreal.matches("De plus en plus de Canadiens sautent des repas"))
        #expect(montreal.matches("Canadiens de Montréal: les dernières nouvelles du hockey"))
        let athletics = try #require(LabNewsConfiguration.all["mlb:11"])
        #expect(!athletics.matches("Sacramento State hires new athletic director for university athletics"))
        #expect(!athletics.matches("UC Davis Athletics announces NCAA facility upgrade"))
        #expect(athletics.matches("Athletics sign veteran pitcher ahead of MLB season opener in Sacramento"))
    }
    @Test func generalFeedUsesPublicRSSWithoutESPNAndHonorsForcedRefresh() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [LabNewsProbe.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = LabPressProvider(api: APIClient(session: session))
        for sport in LabSport.allCases {
            let team = sport.defaultTeam
            let headline = "\(team.fullName) prepare for big matchup"
            let url = sport == .mlb ? "https://www.mlb.com/redsox/news/1"
                : sport == .nfl ? "https://www.patriots.com/news/1"
                : "https://news.google.com/rss/articles/story1"
            let sourceTag = (sport == .nba || sport == .nhl) ? "<source url=\"https://www.cbssports.com\">CBS Sports</source>" : ""
            LabNewsProbe.reset(rss(item(title: headline + (sourceTag.isEmpty ? "" : " - CBS Sports"), url: url, source: sourceTag)))
            let stories = try await provider.news(team: team, force: true)
            #expect(stories.first?.headline == headline)
            let request = try #require(LabNewsProbe.requests.first)
            #expect(request.url?.host != "site.api.espn.com")
            #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
        }
    }
}

private final class LabNewsProbe: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var data = Data()
    nonisolated(unsafe) private static var captured: [URLRequest] = []
    static var requests: [URLRequest] { lock.withLock { captured } }
    static func reset(_ value: Data) { lock.withLock { data = value; captured = [] } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let bytes = Self.lock.withLock { Self.captured.append(request); return Self.data }
        if request.url?.host == "www.bing.com" { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }
}
