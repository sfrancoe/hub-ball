import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct NBAPrototypeTests {
    private func fixture(_ name: String) throws -> NBAJSON {
        let url = try #require(Bundle(for: NBAFixtureToken.self).url(forResource: "nba-\(name)", withExtension: "json"))
        return try NBAParse.json(Data(contentsOf: url))
    }
    @Test func registryHasThirtyUniqueTeams() {
        #expect(NBATeam.all.count == 30)
        #expect(Set(NBATeam.all.map(\.id)).count == 30)
        #expect(NBATeam.all.filter { $0.conference == "East" }.count == 15)
        #expect(NBATeam.boston.fullName == "Boston Celtics")
    }
    @Test @MainActor func nbaPageOrderRestoresMissingPagesAndKeepsHomeFirst() {
        #expect(NBAPage.preferenceKey != HubPreferences.pageOrderKey)
        for sport in LabSport.allCases {
            #expect(NBAPage.ordered(from: "social,players,games,today", sport: sport).map(\.rawValue) ==
                (sport == .nfl ? ["today", "standings", "stats", "fantasy", "news", "social", "games"] :
                    ["today", "stats", "standings", "news", "social", "games"]))
        }
    }
    @Test func combinedGamesFiltersKeepLiveAndExcludeUnplayedResults() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let home = NBASide(teamID: "2", abbreviation: "BOS", name: "Boston", score: 100, quarters: [])
        let away = NBASide(teamID: "3", abbreviation: "NOP", name: "New Orleans", score: 90, quarters: [])
        func game(_ id: String, _ offset: TimeInterval, _ state: String, completed: Bool = false) -> NBAGame {
            NBAGame(id: id, date: now.addingTimeInterval(offset), home: home, away: away,
                    state: state, status: "", completed: completed, venue: "", broadcast: "")
        }
        let games = [game("next", 100, "pre"), game("old", -200, "post", completed: true),
                     game("recent", -100, "post", completed: true), game("live", -50, "in"),
                     game("postponed", -20, "pre")]
        #expect(LabGameFilter.results.select(games, now: now).map(\.id) == ["recent", "old"])
        #expect(LabGameFilter.upcoming.select(games, now: now).map(\.id) == ["live", "next"])
        #expect(LabGameDay.group(games).flatMap(\.games).count == games.count)
    }
    @Test @MainActor func switchingDatesDoesNotReuseThePreviousScoreboard() {
        let session = NBASession(team: .boston)
        let old = session.gamesDay
        old.value = []
        session.selectGamesDate(session.gamesDate.addingTimeInterval(-86400))
        #expect(session.gamesDay !== old)
        #expect(session.gamesDay.value == nil)
        old.error = "Old request failed"
        #expect(session.gamesDay.error == nil)
    }
    @Test func datedScoreboardFiltersToLocalDayAndForcesRefresh() async throws {
        let url = try #require(Bundle(for: NBAFixtureToken.self).url(forResource: "nba-schedule", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let all = try NBAParse.schedule(NBAParse.json(data)).games
        let target = try #require(all.first).date
        NBAProbeProtocol.reset(data)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NBAProbeProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ESPNResearchProvider(api: APIClient(session: session))
        let games = try await provider.scoreboard(on: target, force: true)
        #expect(!games.isEmpty)
        #expect(games.allSatisfy { Calendar.current.isDate($0.date, inSameDayAs: target) })
        #expect(games.count < all.count)
        #expect(NBAProbeProtocol.policies.last == .reloadIgnoringLocalCacheData)
    }
    @Test func seasonBoundaryAndSchedule() throws {
        let schedule = try NBAParse.schedule(fixture("schedule"))
        #expect(schedule.season == "2026-27")
        #expect(schedule.games.count == 4)
        #expect(schedule.games.filter(\.isFinal).count == 2)
        #expect(schedule.games.allSatisfy { $0.home.teamID == "2" || $0.away.teamID == "2" })
        #expect(NBAParse.date("2026-11-03T01:30Z") == NBAParse.date("2026-11-03T01:30:00Z"))
        #expect(NBAParse.date("bad") == nil)
    }
    @Test @MainActor func homeUpcomingKeepsLiveGameFirst() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let side = NBASide(teamID: "2", abbreviation: "BOS", name: "Boston", score: 17, quarters: [])
        func game(_ id: String, _ offset: TimeInterval, _ state: String, completed: Bool = false) -> NBAGame {
            NBAGame(id: id, date: now.addingTimeInterval(offset), home: side, away: side,
                    state: state, status: "", completed: completed, venue: "", broadcast: "")
        }
        let games = [game("future2", 200, "pre"), game("final", -100, "post", completed: true),
                     game("live", -8 * 3600, "in"), game("future1", 100, "pre"),
                     game("past", -86400, "pre"), game("future3", 300, "pre")]
        #expect(NBASession.homeUpcoming(games, now: now).map(\.id) == ["live", "future1", "future2"])
    }
    @Test @MainActor func homeKeepsTodaysGameFromTipoffThroughFinal() throws {
        let start = try #require(NBAParse.date("2026-11-29T21:00:00Z"))
        let now = start.addingTimeInterval(4 * 60)
        func game(_ id: String, _ opponent: String, _ date: Date, _ state: String,
                  home: String = "2", score: Int? = nil) -> NBAGame {
            NBAGame(id: id, date: date,
                    home: NBASide(teamID: home, abbreviation: "", name: "", score: score, quarters: []),
                    away: NBASide(teamID: opponent, abbreviation: "", name: "", score: score, quarters: []),
                    state: state, status: state, completed: state == "post", venue: "", broadcast: "")
        }
        let atlanta = game("atlanta", "1", start.addingTimeInterval(-2 * 86400), "post", score: 87)
        let pending = game("today", "24", start, "pre")
        let dallas = game("dallas", "6", start.addingTimeInterval(86400), "pre")
        let live = game("today", "24", start, "in", score: 20)
        let final = game("today", "24", start, "post", score: 92)
        let unrelated = game("other", "24", start, "in", home: "3", score: 72)
        let schedule = [atlanta, pending, dallas]
        #expect(NBASession.homeUpcoming(schedule, now: now).map(\.id) == ["today", "dallas"])
        #expect(!pending.isLive && pending.awaitsScore(at: now))
        for games in [schedule, [atlanta, dallas], []] {
            let merged = NBASession.mergeSchedule(games, scoreboard: [unrelated, live, live], teamID: "2")
            let first = try #require(NBASession.homeUpcoming(merged, now: now).first)
            #expect(first.id == live.id && first.isLive && first.home.score == 20)
            #expect(merged.filter { $0.id == live.id }.count == 1)
            #expect(!merged.contains { $0.id == unrelated.id })
        }
        let finished = NBASession.mergeSchedule(schedule, scoreboard: [final], teamID: "2")
        #expect(NBASession.homeUpcoming(finished, now: now).map(\.id) == ["dallas"])
        #expect(finished.filter(\.isFinal).max { $0.date < $1.date }?.id == final.id)
        let postponed = game("today", "24", start, "postponed")
        let updated = NBASession.mergeSchedule(schedule, scoreboard: [postponed], teamID: "2")
        #expect(NBASession.homeUpcoming(updated, now: now).map(\.id) == ["dallas"])
    }
    @Test @MainActor func homeScheduleUsesMatchingScoreboardGame() throws {
        let raw = #"{"id":"1","date":"2026-11-08T14:30Z","status":{"type":{"state":"in","completed":false}},"competitions":[{"competitors":[{"homeAway":"home","score":"10","team":{"id":"1"}},{"homeAway":"away","score":"14","team":{"id":"4"}}]}]}"#
        let live = try #require(NBAParse.game(NBAParse.json(Data(raw.utf8))))
        let missingScore = NBAGame(id: live.id, date: live.date,
            home: NBASide(teamID: "1", abbreviation: "", name: "", score: nil, quarters: []),
            away: NBASide(teamID: "4", abbreviation: "", name: "", score: nil, quarters: []),
            state: "in", status: "", completed: false, venue: "", broadcast: "")
        let merged = try #require(NBASession.mergeSchedule([missingScore], scoreboard: [live]).first)
        #expect(merged.home.score == 10 && merged.away.score == 14)
        #expect(NBASession.mergeSchedule([missingScore], scoreboard: []).first?.home.score == nil)
    }
    @Test func boxScoreAndKeyedPlayerColumns() throws {
        let box = try NBAParse.box(fixture("summary"))
        #expect(box.game.id == "401909916")
        #expect(box.game.isFinal)
        #expect(box.teams.count == 2)
        let team = try #require(box.teams.first { $0.id == "2" })
        let tatum = try #require(team.players.first { $0.id == "4065648" })
        #expect(tatum.stats["PTS"] == "19")
        #expect(tatum.stats["AST"] == "9")
        #expect(box.game.home.quarters.reduce(0, +) == box.game.home.score)
        #expect(box.game.away.quarters.reduce(0, +) == box.game.away.score)
    }
    @Test func incompleteAndPostponedNeverBecomeWins() throws {
        let template = #"{"id":"1","date":"2026-11-04T19:00Z","competitions":[{"status":{"type":{"state":"post","completed":true,"shortDetail":"Postponed"}},"competitors":[{"homeAway":"home","team":{"id":"2"}},{"homeAway":"away","team":{"id":"3"}}]}]}"#
        let game = try #require(NBAParse.game(NBAParse.json(Data(template.utf8))))
        #expect(!game.isFinal)
        #expect(game.won("2") == nil)
        #expect(game.home.score == nil)
    }
    @Test func overtimeAndStringScores() throws {
        let raw = #"{"id":"1","date":"2026-11-04T19:00Z","status":{"type":{"state":"post","completed":true,"shortDetail":"Final/OT"}},"competitions":[{"competitors":[{"homeAway":"home","score":"110","team":{"id":"2"},"linescores":[{"value":25},{"value":25},{"value":25},{"value":25},{"value":10}]},{"homeAway":"away","score":"108","team":{"id":"3"}}]}]}"#
        let game = try #require(NBAParse.game(NBAParse.json(Data(raw.utf8))))
        #expect(game.isFinal && game.won("2") == true)
        #expect(game.home.quarters.count == 5)
    }
    @Test func standingsAndLeagueComparisons() throws {
        let standings = try NBAParse.standings(fixture("standings"))
        #expect(standings.count == 30)
        for row in standings { #expect(NBATeam.find(row.id)?.conference == row.conference) }
        #expect(standings.filter { $0.conference == "East" }.count == 15)
        #expect(Set(standings.filter { $0.conference == "East" }.map(\.rank)) == Set(1...15))
        let team = try NBAParse.leaders(fixture("teamleaders"))
        #expect(team.categories.flatMap(\.leaders).allSatisfy { $0.teamID == "2" })
        let league = try NBAParse.leaders(fixture("leaders"))
        #expect(league.categories.first { $0.id == "pointsPerGame" }?.leaders.count == 10)
        #expect(try NBAParse.stats(fixture("stats")).contains { $0.id == "avgPoints" && $0.display == "115.0" })
    }
    @Test func seasonThreesUseExactTotalsAndRankAllPlayers() throws {
        let leaders = try NBAParse.seasonThreePointers(fixture("season-threes"), team: "2")
        #expect(leaders.season == "2026-27")
        let category = try #require(leaders.categories.first)
        #expect(category.id == "threePointFieldGoalsMade")
        #expect(category.leaders.count == 15)
        #expect(category.leaders.prefix(3).map(\.name) == ["Paul George", "Sam Hauser", "Payton Pritchard"])
        #expect(category.leaders.prefix(3).map(\.display) == ["26", "20", "17"])
        #expect(category.leaders.allSatisfy { $0.teamID == "2" })
        #expect(throws: (any Error).self) { try NBAParse.seasonThreePointers(fixture("season-threes"), team: "13") }
    }
    @Test func seasonThreesRejectMissingOrInvalidTotals() throws {
        let template = #"{"team":{"id":"2"},"results":[{"name":"game","leaders":[{"athlete":{"id":"1","displayName":"Player"},"statistics":[{"stats":[{"name":"avgThreePointFieldGoalsMade","value":3.2},{"name":"threePointFieldGoalsMade","value":VALUE}]}]}]}]}"#
        for value in ["null", "-1", "3.2"] {
            let data = Data(template.replacingOccurrences(of: "VALUE", with: value).utf8)
            #expect(throws: (any Error).self) { try NBAParse.seasonThreePointers(NBAParse.json(data), team: "2") }
        }
    }
    @Test func seasonThreesProviderHonorsForceRefresh() async throws {
        let url = try #require(Bundle(for: NBAFixtureToken.self).url(forResource: "nba-season-threes", withExtension: "json"))
        NBAProbeProtocol.reset(try Data(contentsOf: url))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NBAProbeProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ESPNResearchProvider(api: APIClient(session: session))
        _ = try await provider.seasonThreePointers(team: "2", force: true)
        #expect(NBAProbeProtocol.policies.last == .reloadIgnoringLocalCacheData)
        _ = try await provider.seasonThreePointers(team: "2", force: false)
        #expect(NBAProbeProtocol.policies.last == .reloadRevalidatingCacheData)
    }
    @Test func malformedDataFailsInsteadOfPublishingEmptyStandings() throws {
        let empty = try NBAParse.json(Data("{}".utf8))
        #expect(throws: (any Error).self) { try NBAParse.standings(empty) }
        #expect(throws: (any Error).self) { try NBAParse.schedule(empty) }
        #expect(throws: (any Error).self) { try NBAParse.box(empty) }
    }
    @Test func headlinesRetainSourceWordingAndTeamFiltering() throws {
        let json = try fixture("news")
        let news = try NBAParse.news(json, team: "2")
        #expect(!news.isEmpty)
        #expect(news.allSatisfy { item in json["articles"].array.contains { $0["headline"].string == item.headline } })
        #expect(news.allSatisfy { $0.url.scheme == "https" })
        #expect(try NBAParse.news(json, team: "no-team").isEmpty)
    }
    @Test func newspapersDecodeSharedMLBFormatAndHonorRefresh() async throws {
        let url = try #require(Bundle(for: NBAFixtureToken.self).url(forResource: "nba-newspaper", withExtension: "json"))
        let data = try Data(contentsOf: url)
        NBAProbeProtocol.reset(data)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NBAProbeProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = NBANewspaperProvider(api: APIClient(session: session))
        let source = try #require(NBATeam.boston.newsSources?.first)
        let snapshot = try await provider.feed(team: .boston, source: source, force: true)
        #expect(snapshot.feed.source == "The Boston Globe")
        #expect(snapshot.feed.articles.count == 2)
        #expect(snapshot.feed.articles.first?.title == "Jayson Tatum enjoys another trip ‘home’ to North Carolina with big effort for Celtics in win at Charlotte")
        #expect(NBAProbeProtocol.policies.last == .reloadIgnoringLocalCacheData)
        _ = try await provider.feed(team: .boston, source: source, force: false)
        #expect(NBAProbeProtocol.policies.last == .reloadRevalidatingCacheData)
    }
    @Test func newspapersRejectWrongTeamsSourcesAndUnsafeArticles() async throws {
        let url = try #require(Bundle(for: NBAFixtureToken.self).url(forResource: "nba-newspaper", withExtension: "json"))
        let original = try String(contentsOf: url, encoding: .utf8)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NBAProbeProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = NBANewspaperProvider(api: APIClient(session: session))
        let source = try #require(NBATeam.boston.newsSources?.first)
        for (before, after) in [("\"team_id\": \"2\"", "\"team_id\": \"13\""),
                                ("\"source_key\": \"globe\"", "\"source_key\": \"herald\""),
                                ("https://www.bostonglobe.com/2026/", "https://example.com/2026/"),
                                ("https://www.bostonglobe.com/2026/", "javascript:alert(1)//2026/")] {
            NBAProbeProtocol.reset(Data(original.replacingOccurrences(of: before, with: after).utf8))
            do {
                _ = try await provider.feed(team: .boston, source: source, force: true)
                Issue.record("Accepted mismatched newspaper snapshot")
            } catch { #expect(error is URLError) }
        }
    }
    @Test @MainActor func newspapersAreIndependentAndOnlyConfiguredForBoston() {
        let boston = NBASession(team: .boston)
        #expect(boston.newspapers.map(\.id) == ["globe", "herald", "masslive", "athletic"])
        #expect(boston.newspapers[0].section !== boston.newspapers[1].section)
        let other = NBASession(team: NBATeam.find("13")!)
        #expect(other.newspapers.isEmpty)
    }
    @Test func socialWindowDeduplicationAndUnknownMetrics() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func post(_ id: String, age: Double, likes: Int?, team: String = "2", host: String = "x.com") -> NBASocialPost {
            NBASocialPost(id: id, teamID: team, text: "fixture", author: "fixture", url: URL(string: "https://\(host)/team/status/\(id)")!, published: now.addingTimeInterval(-age), likes: likes)
        }
        let posts = [post("a", age: 100, likes: 2), post("a", age: 100, likes: 5), post("b", age: 90_000, likes: 900), post("c", age: -1, likes: 1000), post("d", age: 100, likes: nil), post("e", age: 100, likes: 20, team: "3"), post("f", age: 100, likes: 300, host: "evil.example")]
        let ranked = NBASocial.select(posts, team: "2", mode: .popular, now: now)
        #expect(ranked.map(\.id) == ["a"])
        #expect(ranked.first?.likes == 5)
        #expect(NBASocial.select(posts, team: "2", mode: .recent, now: now).count == 3)
    }
    @Test func snapshotDecodeAndProvenance() throws {
        let raw = #"{"generated_at":"2026-11-07T12:00:00+00:00","likes_as_of":"2026-11-07T12:00:00+00:00","source_kind":"syndication-lab","team_id":"2","recent":[{"id":"1","text":"Fixture","url":"https://x.com/celtics/status/1","published":"2026-11-07T11:00:00+00:00","likes":4,"author":"Celtics","handle":"celtics","quoted_text":"Quote","quoted_author":"Someone","quoted_handle":"quoted","avatar":"https://example.org/avatar.jpg","media":"https://example.org/media.jpg"}],"popular":[]}"#
        let feed = try JSONDecoder().decode(NBASocialFeed.self, from: Data(raw.utf8))
        #expect(feed.teamID == "2")
        #expect(feed.recent.first?.handle == "celtics")
        #expect(feed.recent.first?.quotedText == "Quote")
        #expect(feed.recent.first?.quotedHandle == "quoted")
        #expect(feed.recent.first?.avatar == "https://example.org/avatar.jpg")
        #expect(feed.recent.first?.media == "https://example.org/media.jpg")
        #expect(feed.generatedDate != nil)
        #expect(NBASocialFeed.permits("syndication-lab", labBuild: true))
        #expect(!NBASocialFeed.permits("syndication-lab", labBuild: false))
        #expect(NBASocialFeed.permits("licensed", labBuild: false))
        #if HUB_TESTFLIGHT_X_FEEDS || HUB_NBA_PROTOTYPE || (DEBUG && HUB_PRIVATE_X_FEEDS)
        #expect(feed.permitted)
        let post = try #require(feed.posts(mode: .recent, team: "2").first)
        #expect(post.quotedHandle == "quoted")
        #expect(post.avatar == "https://example.org/avatar.jpg")
        #expect(post.media == "https://example.org/media.jpg")
        #else
        #expect(!feed.permitted)
        #expect(feed.posts(mode: .recent, team: "2").isEmpty)
        #endif
    }
    @Test @MainActor func lastGoodSurvivesFailureCancellationAndRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let section = NBASection<[String]>(key: "test", directory: directory)
        #expect(await section.load { ["last good"] })
        let date = section.updated
        #expect(!(await section.load { throw URLError(.notConnectedToInternet) }))
        #expect(section.value == ["last good"] && section.updated == date && section.error != nil)
        #expect(!section.isFresh)
        let other = NBASection<[String]>(key: "test", directory: directory)
        #expect(!(await other.load { throw CancellationError() }))
        #expect(other.value == ["last good"] && other.error == nil)
        #expect(other.savedSnapshot && !other.isFresh)
    }
    @Test func providerRejectsWrongTeamAndHonorsForceRefresh() async throws {
        let url = try #require(Bundle(for: NBAFixtureToken.self).url(forResource: "nba-schedule", withExtension: "json"))
        NBAProbeProtocol.reset(try Data(contentsOf: url))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NBAProbeProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ESPNResearchProvider(api: APIClient(session: session))
        do { _ = try await provider.schedule(team: "13", force: false); Issue.record("Accepted another team's data") }
        catch { #expect(error is URLError) }
        _ = try await provider.schedule(team: "2", force: true)
        #expect(NBAProbeProtocol.policies.last == .reloadIgnoringLocalCacheData)
        _ = try await provider.schedule(team: "2", force: false)
        #expect(NBAProbeProtocol.policies.last == .reloadRevalidatingCacheData)
    }
    @Test func diskCacheEvictsOldestAndRejectsOversizedFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for index in 0..<130 {
            await NBAFileCache(name: "nba-\(index).json", directory: directory).write(Data("{}".utf8))
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files.count == 128)
        let large = NBAFileCache(name: "nba-large.json", directory: directory)
        await large.write(Data(repeating: 0, count: 2_097_153))
        #expect(await large.read() == nil)
    }
    @Test func homeSchedulesSurviveRawCacheChurnWithinExistingLimits() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let schedule = NBAFileCache(name: "nba-bdl-v1-schedule-16.json", directory: directory)
        let saved = Data("saved schedule".utf8)
        await schedule.write(saved)
        // Count pressure, then byte pressure: both used to remove the oldest Home.
        for index in 0..<140 {
            await NBAFileCache(name: "nba-bdl-raw-\(index).json", directory: directory).write(Data(repeating: 1, count: 80_000))
        }
        #expect(await schedule.read() == saved)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        let size = try files.reduce(0) { try $0 + ($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        #expect(files.count <= 128 && size <= 8_388_608)
        // Protection must not turn an expired snapshot into permanent saved data.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-8 * 86400)],
            ofItemAtPath: directory.appending(path: "nba-bdl-v1-schedule-16.json").path)
        await NBAFileCache(name: "nba-trigger.json", directory: directory).write(Data("{}".utf8))
        #expect(await schedule.read() == nil)
    }
    #if HUB_NBA_PROTOTYPE || HUB_FOUR_SPORTS
    @Test func paidEndpointsAreBlockedBeforeNetwork() async {
        NBAProbeProtocol.reset(Data("{}".utf8))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NBAProbeProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let api = APIClient(session: session)
        for path in ["https://api.autumnlane.io/api/x-discovery?team=redsox", "https://api.autumnlane.io/api/x-posts?team=redsox", "https://api.x.ai/v1/chat/completions"] {
            do { _ = try await api.data(.url(URL(string: path)!)); Issue.record("Paid endpoint was not blocked") }
            catch { if case APIError.http(status: 403) = error {} else { Issue.record("Wrong failure: \(error)") } }
        }
        #expect(NBAProbeProtocol.policies.isEmpty)
    }
    #endif
}
private final class NBAFixtureToken: NSObject {}

private final class NBAProbeProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bytes = Data()
    nonisolated(unsafe) private static var seen: [URLRequest.CachePolicy] = []
    static var policies: [URLRequest.CachePolicy] { lock.withLock { seen } }
    static func reset(_ data: Data) { lock.withLock { bytes = data; seen = [] } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let data = Self.lock.withLock { Self.seen.append(request.cachePolicy); return Self.bytes }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
