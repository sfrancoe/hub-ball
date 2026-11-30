import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct LabSocialTests {
    #if HUB_TESTFLIGHT_X_FEEDS
    static var expectedHost: String? { HubStatsConfiguration.origin?.host }
    #else
    static let expectedHost = "raw.githubusercontent.com"
    #endif
    #if HUB_TESTFLIGHT_X_FEEDS
    @Test func retriesMissingPatriotsSnapshotThroughTheExistingMirror() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LabSocialProbe.self]
        let urlSession = URLSession(configuration: config)
        defer { urlSession.invalidateAndCancel() }
        let team = LabSport.nfl.defaultTeam
        let provider = NBASocialSnapshotProvider(api: APIClient(session: urlSession))
        let fixtureBytes = try fixture(team)
        let privateRoute = try NBASocialSnapshotProvider.snapshotURL(team: team)
        for status in [404, 500, 503] {
            LabSocialProbe.reset(fixtureBytes, initialStatus: status)
            _ = try await provider.feed(team: team, force: true)
            #expect(LabSocialProbe.requests.compactMap(\.url) == [privateRoute, NBASocialSnapshotProvider.mirrorURL(team: team)])
        }
        for status in [401, 403, 429] {
            LabSocialProbe.reset(fixtureBytes, initialStatus: status)
            do {
                _ = try await provider.feed(team: team, force: true)
                Issue.record("Expected HTTP failure")
            } catch APIError.http(let returned) { #expect(returned == status) }
            #expect(LabSocialProbe.requests.compactMap(\.url) == [privateRoute])
        }
        LabSocialProbe.reset(fixtureBytes, initialStatus: URLError.cancelled.rawValue)
        do {
            _ = try await provider.feed(team: team, force: true)
            Issue.record("Expected cancellation")
        } catch { #expect(APIError.isCancellation(error)) }
        #expect(LabSocialProbe.requests.compactMap(\.url) == [privateRoute])

        var wrongTeam = try #require(JSONSerialization.jsonObject(with: fixtureBytes) as? [String: Any])
        wrongTeam["team_id"] = "24"
        let invalid = [Data("malformed".utf8), try JSONSerialization.data(withJSONObject: wrongTeam),
                       try fixture(team, sport: "nba"), try fixture(team, listURL: "https://x.com/i/lists/1")]
        for bytes in invalid {
            for status in [200, 503] {
                LabSocialProbe.reset(bytes, initialStatus: status)
                await #expect(throws: (any Error).self) { try await provider.feed(team: team, force: true) }
                let expected = status == 200 ? [privateRoute] : [privateRoute, NBASocialSnapshotProvider.mirrorURL(team: team)]
                #expect(LabSocialProbe.requests.compactMap(\.url) == expected)
            }
        }
    }
    #endif

    @Test func mirrorDoesNotBypassAccessControlsOrRateLimits() {
        for status in [404, 410, 500, 502, 503] {
            #expect(NBASocialSnapshotProvider.canUseMirror(after: APIError.http(status: status)))
        }
        for status in [400, 401, 403, 429] {
            #expect(!NBASocialSnapshotProvider.canUseMirror(after: APIError.http(status: status)))
        }
        #expect(!NBASocialSnapshotProvider.canUseMirror(after: SocialFeedError.invalidSnapshot))
        #expect(!NBASocialSnapshotProvider.canUseMirror(after: APIError.cancelled))
    }

    @Test @MainActor func liveXCadenceFollowsTheSelectedTeamAndStopsAtFinal() {
        func game(_ id: String, _ homeID: String, _ awayID: String, state: String) -> NBAGame {
            NBAGame(id: id, date: .now,
                    home: NBASide(teamID: homeID, abbreviation: "HOME", name: "Home", score: 30, quarters: []),
                    away: NBASide(teamID: awayID, abbreviation: "AWAY", name: "Away", score: 34, quarters: []),
                    state: state, status: "", completed: state == "post", venue: "", broadcast: "")
        }
        let live = game("giants-colts", "11", "19", state: "in")
        let final = game("giants-colts", "11", "19", state: "post")
        let other = game("other-game", "1", "2", state: "in")
        #expect(NBASession.selectedTeamHasLiveGame(teamID: "19", scoreboard: [live, other], schedule: nil))
        #expect(NBASession.selectedTeamHasLiveGame(teamID: "11", scoreboard: nil, schedule: [live]))
        #expect(!NBASession.selectedTeamHasLiveGame(teamID: "19", scoreboard: [other], schedule: nil))
        #expect(!NBASession.selectedTeamHasLiveGame(teamID: "19", scoreboard: [final, other], schedule: [live]))
        #expect(!NBASession.selectedTeamHasLiveGame(teamID: "19", scoreboard: nil, schedule: nil))
    }

    @Test @MainActor func selectedTeamFeedRefreshesAtTwentySecondsLiveAndSixtyAfterFinal() async throws {
        var now = Date(timeIntervalSince1970: 1000)
        func game(_ state: String) -> NBAGame {
            NBAGame(id: "patriots-chargers", date: now,
                    home: NBASide(teamID: "24", abbreviation: "LAC", name: "Chargers", score: 10, quarters: []),
                    away: NBASide(teamID: "17", abbreviation: "NE", name: "Patriots", score: 35, quarters: []),
                    state: state, status: state, completed: state == "post", venue: "", broadcast: "")
        }
        let live = game("in")
        var current = live
        var attempts = 0
        let scheduler = RefreshScheduler(now: { now })
        defer { scheduler.stop() }
        scheduler.register("social", isLive: {
            NBASession.selectedTeamHasLiveGame(teamID: "17", scoreboard: [current], schedule: [live])
        }) { attempts += 1; return true }
        func check(at time: TimeInterval, attempts expected: Int) async throws {
            scheduler.setVisible(false, observer: "test", jobs: ["social"])
            now = Date(timeIntervalSince1970: time)
            scheduler.setVisible(true, observer: "test", jobs: ["social"])
            try await Task.sleep(for: .milliseconds(40))
            #expect(attempts == expected)
        }
        try await check(at: 1000, attempts: 1)
        try await check(at: 1019, attempts: 1)
        try await check(at: 1020, attempts: 2)
        current = game("post")
        try await check(at: 1079, attempts: 2)
        try await check(at: 1080, attempts: 3)
    }

    @Test @MainActor func patriotsDefaultTeamHasPublishedFeedRouteAndLabOnlyBootstrap() throws {
        let team = LabSport.nfl.defaultTeam
        #expect(team.abbreviation == "NE")
        #expect(team.x?.listURL?.absoluteString == "https://x.com/i/lists/1574085879840342016")
        #expect(try NBASocialSnapshotProvider.snapshotURL(team: team).path.hasSuffix("/data/nfl/NE/x-feed.json"))
        #expect(NBASocialFeed.permits("browser-lab", labBuild: true))
        #expect(!NBASocialFeed.permits("browser-lab", labBuild: false))
    }
    #if HUB_FOUR_SPORTS
    @Test @MainActor func enforcesBuildSourcePolicyAcrossSports() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let samples: [(LabSport, String)] = [(.mlb, "CHC"), (.nfl, "CHI"), (.nba, "NY"), (.nfl, "BUF"), (.nhl, "BOS")]
        for (sport, abbreviation) in samples {
            let team = try #require(sport.teams.first { $0.abbreviation == abbreviation })
            let source = try #require(team.socialSourceURL)
            if abbreviation == "CHC" { #expect(source.absoluteString == "https://x.com/Cubs") }
            let data = try JSONSerialization.data(withJSONObject: [
                "generated_at": "2026-11-19T14:00:00Z", "likes_as_of": "2026-11-19T14:00:00Z",
                "source_kind": "syndication-lab", "team_id": team.id, "sport": sport.key,
                "source_url": source.absoluteString, "recent": [], "popular": []
            ])
            let section = NBASection<NBASocialFeed>(key: abbreviation, directory: directory)
            let loaded = await section.load {
                if sport == .mlb { return try MLBSocialSnapshotProvider.parse(data, team: team) }
                let feed = try JSONDecoder().decode(NBASocialFeed.self, from: data)
                try NBASocialSnapshotProvider.validate(feed, team: team)
                return feed
            }
            #if HUB_TESTFLIGHT_X_FEEDS || (DEBUG && HUB_PRIVATE_X_FEEDS)
            #expect(loaded)
            #expect(section.value?.teamID == team.id)
            #expect(section.error == nil)
            #else
            #expect(!loaded)
            #expect(section.value == nil)
            #expect(section.error == "In-app X posts are unavailable for this team in this build.")
            #endif
        }
    }
    #endif
    private func configured(_ sport: LabSport) throws -> NBATeam {
        try #require(sport.teams.first { $0.x?.listURL != nil })
    }
    private func fixture(_ team: NBATeam, sport: String? = nil, listURL: String? = nil) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "generated_at": "2026-11-08T12:00:00+00:00", "likes_as_of": "2026-11-08T12:00:00+00:00",
            "source_kind": "licensed", "team_id": team.id, "sport": sport ?? team.sport.key,
            "source_url": listURL ?? team.x!.listURL!.absoluteString, "recent": [], "popular": []
        ])
    }
    @Test func verifiedRegistriesAndDistinctRoutes() throws {
        for sport in [LabSport.nfl, .nhl] {
            let team = try configured(sport)
            let url = try NBASocialSnapshotProvider.snapshotURL(team: team)
            #expect(url.path.hasSuffix("/data/\(sport.key)/\(team.abbreviation)/x-feed.json"))
            #expect(url.host == Self.expectedHost)
            #expect(team.hasSocialSource)
            var unmapped = team
            unmapped.x = nil
            #expect(!unmapped.hasSocialSource)
            #expect(throws: (any Error).self) { try NBASocialSnapshotProvider.snapshotURL(team: unmapped) }
        }
        #expect(try NBASocialSnapshotProvider.snapshotURL(team: .boston).path.hasSuffix("/data/nba/BOS/x-feed.json"))
        #expect(LabXSource(listID: "not-a-number").listURL == nil)
    }
    @Test func rejectsOtherSportAndWrongListEvenWhenTeamIDMatches() throws {
        for sport in [LabSport.nba, .nfl, .nhl] {
            let team = try configured(sport)
            let decoder = JSONDecoder()
            let valid = try decoder.decode(NBASocialFeed.self, from: fixture(team))
            try NBASocialSnapshotProvider.validate(valid, team: team)
            let wrongSport = try decoder.decode(NBASocialFeed.self, from: fixture(team, sport: "mlb"))
            #expect(throws: (any Error).self) { try NBASocialSnapshotProvider.validate(wrongSport, team: team) }
            let wrongList = try decoder.decode(NBASocialFeed.self, from: fixture(team, listURL: "https://x.com/i/lists/1"))
            #expect(throws: (any Error).self) { try NBASocialSnapshotProvider.validate(wrongList, team: team) }
        }
    }
    @Test func fetchesOnlySportSnapshotAndHonorsForceRefresh() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LabSocialProbe.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = NBASocialSnapshotProvider(api: APIClient(session: session))
        for sport in [LabSport.nfl, .nhl] {
            let team = try configured(sport)
            LabSocialProbe.reset(try fixture(team))
            _ = try await provider.feed(team: team, force: false)
            _ = try await provider.feed(team: team, force: true)
            #expect(LabSocialProbe.requests.map(\.cachePolicy) == [.reloadRevalidatingCacheData, .reloadIgnoringLocalCacheData])
            #expect(LabSocialProbe.requests.allSatisfy { $0.url == (try? NBASocialSnapshotProvider.snapshotURL(team: team)) })
        }
    }
    @Test @MainActor func allTeamsHaveDistinctXDestinationsAndScheduleOnlyLabFeeds() throws {
        var urls = Set<URL>()
        for sport in LabSport.allCases {
            #expect(sport.teams.count == sport.teamCount)
            for team in sport.teams {
                let url = try #require(team.socialSourceURL)
                #expect(url.scheme == "https" && url.host == "x.com")
                #expect(url.path.count > 1 && url.query == nil)
                #expect(urls.insert(url).inserted)
                #if HUB_TESTFLIGHT_X_FEEDS
                let session = NBASession(team: team)
                #expect(session.jobs("social") == ["social", "scoreboard"])
                #expect(session.jobs("home-reading") == ["news", "social"])
                #elseif HUB_X_TEAM_LINKS
                #expect(NBASession(team: team).jobs("social").isEmpty)
                #else
                #expect(NBASession(team: team).jobs("social") == ["social"])
                #endif
            }
        }
        #expect(urls.count == 124)
        var unmapped = LabSport.nfl.defaultTeam
        unmapped.x = nil
        #expect(NBASession(team: unmapped).jobs("social").isEmpty)
    }
    @Test @MainActor func everyNFLTeamHasItsOwnValidatedFeed() throws {
        let teams = LabSport.nfl.teams
        #expect(teams.count == 32)
        #expect(Set(teams.compactMap { $0.x?.listURL }).count == 32)
        for team in teams {
            #expect(try NBASocialSnapshotProvider.snapshotURL(team: team).path.hasSuffix("/data/nfl/\(team.abbreviation)/x-feed.json"))
            let feed = try JSONDecoder().decode(NBASocialFeed.self, from: fixture(team))
            try NBASocialSnapshotProvider.validate(feed, team: team)
        }
    }
    @Test @MainActor func everyMLBAndNBATeamUsesValidatedLabSnapshots() throws {
        for sport in [LabSport.mlb, .nba] {
            #expect(sport.teams.count == 30)
            for team in sport.teams {
                if sport == .mlb {
                    let hub = try #require(team.hubTeamID.flatMap(HubTeam.init(rawValue:)))
                    let source = team.hubTeamID == "boston" ? "https://x.com/i/lists/1431748439818346496" : "https://x.com/\(hub.xHandle)"
                    let url = try MLBSocialSnapshotProvider.snapshotURL(team: team)
                    #expect(url.host == Self.expectedHost)
                    #expect(url.path.hasSuffix("/data/mlb/\(team.abbreviation)/x-feed.json"))
                    _ = try MLBSocialSnapshotProvider.parse(fixture(team, listURL: source), team: team)
                    #expect(throws: (any Error).self) { try MLBSocialSnapshotProvider.parse(fixture(team, sport: "nba", listURL: source), team: team) }
                    #expect(throws: (any Error).self) { try MLBSocialSnapshotProvider.parse(fixture(team, listURL: "https://x.com/unrelated"), team: team) }
                    let wrongTeam = try #require(sport.teams.first { $0.id != team.id })
                    #expect(throws: (any Error).self) { try MLBSocialSnapshotProvider.parse(fixture(team, listURL: source), team: wrongTeam) }
                } else {
                    let feed = try JSONDecoder().decode(NBASocialFeed.self, from: fixture(team))
                    try NBASocialSnapshotProvider.validate(feed, team: team)
                }
            }
        }
    }
    @Test @MainActor func everyNHLTeamHasItsOwnValidatedFeed() throws {
        let teams = LabSport.nhl.teams
        #expect(teams.count == 32)
        #expect(Set(teams.compactMap { $0.x?.listURL }).count == 32)
        for team in teams {
            #expect(try NBASocialSnapshotProvider.snapshotURL(team: team).path.hasSuffix("/data/nhl/\(team.abbreviation)/x-feed.json"))
            let feed = try JSONDecoder().decode(NBASocialFeed.self, from: fixture(team))
            try NBASocialSnapshotProvider.validate(feed, team: team)
        }
        for (abbreviation, retiredList) in [("FLA", "2119452948002459769"), ("LA", "2119453270464774591")] {
            let team = try #require(teams.first { $0.abbreviation == abbreviation })
            let stale = try JSONDecoder().decode(NBASocialFeed.self, from: fixture(team, listURL: "https://x.com/i/lists/\(retiredList)"))
            #expect(throws: (any Error).self) { try NBASocialSnapshotProvider.validate(stale, team: team) }
        }
    }
}

private final class LabSocialProbe: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bytes = Data()
    nonisolated(unsafe) private static var seen: [URLRequest] = []
    static var requests: [URLRequest] { lock.withLock { seen } }
    nonisolated(unsafe) private static var firstStatus = 200
    static func reset(_ data: Data, initialStatus: Int = 200) {
        lock.withLock { bytes = data; seen = []; firstStatus = initialStatus }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (data, status) = Self.lock.withLock {
            Self.seen.append(request)
            return (Self.bytes, Self.seen.count == 1 ? Self.firstStatus : 200)
        }
        if status == URLError.cancelled.rawValue {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
