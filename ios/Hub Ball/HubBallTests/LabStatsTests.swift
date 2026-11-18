import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct LabStatsTests {
    @Test func twoTeamConfigurationIsFiniteAndCanonical() {
        #expect(LabStatsConfiguration.validatedTeamIDs("23,2", defaultID: 23) == [23, 2])
        for value in ["", "23,23", "23,2,23", "23,22", "23, 2", "023,2", "2"] {
            #expect(LabStatsConfiguration.validatedTeamIDs(value, defaultID: 23).isEmpty)
        }
    }
    @Test(arguments: [2, 23]) func teamScopedProfilesUseTheInjectedTransport(teamID: Int) async throws {
        SharedStatsStub.reset(teamID: teamID)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SharedStatsStub.self]
        let transport = LabStatsTransport(origin: URL(string: "https://shared.fixture.invalid")!, teamID: teamID, scopedProfiles: true,
                                          api: APIClient(session: URLSession(configuration: configuration)),
                                          directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let players = BDLPlayers(client: BDLClient(credential: { nil }, lab: transport), sharedStats: transport)
        #expect(try await players.player(7).name == "Fixture Player")
        for phase in BDLCareerPhase.allCases {
            let career = try await players.career(7, phase: phase, saved: nil, force: false, progress: { _ in })
            #expect(career.validity?.teamID == teamID)
        }
        #expect(SharedStatsStub.requests.count == 3)
        #expect(SharedStatsStub.requests.allSatisfy { $0.url?.path.hasPrefix("/api/lab-stats/v1/nba/teams/\(teamID)/players/7/") == true && $0.value(forHTTPHeaderField: "Authorization") == nil })
    }
    private func service(teamID: Int = 2) -> LabStatsTransport {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [SharedStatsStub.self]
        return LabStatsTransport(origin: URL(string: "https://shared.fixture.invalid")!, teamID: teamID, api: APIClient(session: URLSession(configuration: config)),
                                 directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    }
    @Test func homeCoalescesWithoutReadingProviderCredential() async throws {
        SharedStatsStub.reset()
        let transport = service()
        let client = BDLClient(credential: { nil }, lab: transport)
        async let schedule = client.pages("/nba/v1/games?team_ids[]=2&seasons[]=2026&per_page=100", ttl: 20, force: false)
        async let standings = client.pages("/nba/v1/standings?season=2026", ttl: 20, force: false)
        async let averages = client.pages("/nba/v1/season_averages/general?season=2026", ttl: 3600, force: false)
        async let players = client.pages("/nba/v1/players/active?per_page=100", ttl: 86400, force: false)
        let (s,t,a,p) = try await (schedule,standings,averages,players)
        #expect(s.rows.count == 1 && t.rows.count == 1 && a.rows.count == 1 && p.rows.count == 1)
        #expect(SharedStatsStub.requests.count == 1)
        #expect(SharedStatsStub.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
        #expect(Date().timeIntervalSince(s.date) >= 119) // Preserve source fetch age.
    }
    @Test func biographyAndBothCareerPhasesDecodeWithoutAKey() async throws {
        SharedStatsStub.reset()
        let transport = service(), client = BDLClient(credential: { nil }, lab: service())
        let bio = try await BDLPlayers(client: client).player(7)
        #expect(bio.id == 7 && bio.name == "Fixture Player")
        for phase in BDLCareerPhase.allCases {
            let career = try await transport.career(7, phase: phase, force: false)
            #expect(career.total.games == 2)
            #expect(career.total.value(.pts, perGame: true) == 25)
            #expect(career.total.value(.reb, perGame: true) == nil)
        }
        #expect(SharedStatsStub.requests.allSatisfy { $0.url?.host == "shared.fixture.invalid" && $0.value(forHTTPHeaderField: "Authorization") == nil })
    }
    @Test func expiredIndependentSectionAndUnknownRoutesFailClosed() async throws {
        SharedStatsStub.reset(expiredScoreboard: true)
        let transport = service()
        await #expect(throws: LabStatsError.self) { try await transport.request("/nba/v1/games?dates[]=2026-11-12", force: false) }
        let leaders = try await transport.request("/nba/v1/season_averages/general", force: false)
        #expect(try leaders.json["data"].array.count == 1)
        await #expect(throws: LabStatsError.self) { try await transport.request("/nba/v1/games?team_ids[]=18", force: false) }
        await #expect(throws: LabStatsError.self) { try await transport.request("/nba/v1/stats?player_ids[]=7", force: false) }
    }
    @Test func forceRefreshRevalidatesAndPendingIsAnExplicitState() async throws {
        SharedStatsStub.reset()
        let transport = service()
        try await transport.refreshHome(); try await transport.refreshHome()
        #expect(SharedStatsStub.requests.count == 2)
        #expect(SharedStatsStub.requests.last?.cachePolicy == .reloadIgnoringLocalCacheData)
        SharedStatsStub.reset(pending: true)
        await #expect(throws: LabStatsError.self) { try await transport.career(7, phase: .regular, force: true) }
    }
    @Test func savedSnapshotsCannotCrossServiceOrigins() async throws {
        SharedStatsStub.reset()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [SharedStatsStub.self]
        let api = APIClient(session: URLSession(configuration: config))
        let first = LabStatsTransport(origin: URL(string: "https://first.fixture.invalid")!, api: api, directory: directory)
        try await first.refreshHome()
        SharedStatsStub.reset(errorStatus: 503)
        let same = LabStatsTransport(origin: URL(string: "https://first.fixture.invalid")!, api: api, directory: directory)
        let other = LabStatsTransport(origin: URL(string: "https://other.fixture.invalid")!, api: api, directory: directory)
        _ = try await same.request("/nba/v1/standings", force: false)
        await #expect(throws: (any Error).self) { try await other.request("/nba/v1/standings", force: false) }
    }
    @Test(arguments: [2, 23]) @MainActor func refreshedHomeReplacesEveryLeadersScopeWithinLegacyTTL(teamID: Int) async throws {
        SharedStatsStub.reset(version: 1, teamID: teamID)
        let transport = service(teamID: teamID), directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = BDLProvider(client: BDLClient(credential: { nil }, lab: transport))
        let team = try #require(NBATeam.all.first { $0.id == BDLParse.teamIDs[teamID] })
        let session = NBASession(team: team, provider: provider, leaderCacheDirectory: directory, sharedStats: transport)
        #expect(await session.load("leaders"))
        #expect(session.teamLeaders.value?.categories.first?.leaders.first?.value == 20)
        SharedStatsStub.reset(version: 2, teamID: teamID)
        await session.refresh("today")
        for section in [session.teamLeaders, session.leagueLeaders, session.conferenceLeaders] {
            #expect(section.value?.categories.first?.leaders.first?.value == 40)
            #expect(section.validity?.generation == "2")
        }
        #expect(SharedStatsStub.requests.count == 1) // One composite refresh, no extra paid/provider work.
        #expect(SharedStatsStub.requests.first?.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(await session.load("leaders"))
        #expect(session.teamLeaders.value?.categories.first?.leaders.first?.value == 40)
    }
    @Test func philadelphiaMapsToItsAppIdentityAndRejectsCelticsPayloads() async throws {
        #expect(BDLParse.teamIDs[23] == "20")
        #expect(NBATeam.all.first { $0.id == "20" }?.abbreviation == "PHI")
        SharedStatsStub.reset(teamID: 23)
        let transport = service(teamID: 23)
        let receipt = try await transport.request("/nba/v1/games?team_ids[]=23", force: false)
        #expect(receipt.validity?.teamID == 23)
        for phase in BDLCareerPhase.allCases {
            #expect(try await transport.career(7, phase: phase, force: false).total.games == 2)
        }
        #expect(SharedStatsStub.requests.first?.url?.path.contains("/teams/23/home/") == true)
        await #expect(throws: LabStatsError.self) { try await transport.request("/nba/v1/games?team_ids[]=2", force: false) }
        await #expect(throws: LabStatsError.self) { try await transport.request("/nba/v1/players/active?team_ids[]=2", force: false) }
        SharedStatsStub.reset(teamID: 2)
        let wrong = service(teamID: 23)
        await #expect(throws: LabStatsError.self) { try await wrong.request("/nba/v1/standings", force: false) }
        await #expect(throws: LabStatsError.self) { try await wrong.request("/nba/v1/players/7", force: false) }
        await #expect(throws: LabStatsError.self) { try await wrong.career(7, phase: .regular, force: false) }
    }
    @Test func sharedPhiladelphiaRosterWithoutAveragesProjectsAWorkingEmptyProfile() async throws {
        SharedStatsStub.reset(teamID: 23)
        let transport = service(teamID: 23), client = BDLClient(credential: { nil }, lab: service(teamID: 23))
        let feed = try await BDLProvider(client: client).leaders(team: "20", force: false)
        #expect(feed.profilePlayers?.count == 2)
        let rows = LabLeaderTable.homeRows(feed, sport: .nba, sort: "pointsPerGame", ascending: false)
        #expect(rows.count == 2)
        #expect(rows.last?.athleteID == "bdl-8" && rows.last?.stats.isEmpty == true)
        #expect(try await BDLPlayers(client: client).player(8).id == 8)
        for phase in BDLCareerPhase.allCases {
            #expect(try await transport.career(8, phase: phase, force: false).total.games == 0)
        }
    }
    @Test func profileDiskSnapshotsCannotCrossTeamsAtTheSameOrigin() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [SharedStatsStub.self]
        let api = APIClient(session: URLSession(configuration: config)), origin = URL(string: "https://same.fixture.invalid")!
        SharedStatsStub.reset(teamID: 2)
        let first = LabStatsTransport(origin: origin, teamID: 2, api: api, directory: directory)
        _ = try await first.request("/nba/v1/players/7", force: false)
        _ = try await first.career(7, phase: .regular, force: false)
        SharedStatsStub.reset(errorStatus: 503)
        let same = LabStatsTransport(origin: origin, teamID: 2, api: api, directory: directory)
        let other = LabStatsTransport(origin: origin, teamID: 23, api: api, directory: directory)
        #expect(first.cacheNamespace != other.cacheNamespace)
        _ = try await same.request("/nba/v1/players/7", force: false)
        await #expect(throws: (any Error).self) { try await other.request("/nba/v1/players/7", force: false) }
        await #expect(throws: (any Error).self) { try await other.career(7, phase: .regular, force: false) }
    }
    @Test @MainActor func parsedDiskRestoreRejectsAnotherTeamsValidity() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), now = Date()
        defer { try? FileManager.default.removeItem(at: directory) }
        let metadata = LabStatsValidity(generation: "1", season: BDLParse.season(now), teamID: 2, fetched: now,
                                        freshUntil: now.addingTimeInterval(60), usableUntil: now.addingTimeInterval(300))
        let bos = NBASection<[Int]>(key: "same-file", directory: directory, requiresValidity: true, expectedTeamID: 2)
        #expect(await bos.load(validityAt: { metadata }) { [2] })
        let phi = NBASection<[Int]>(key: "same-file", directory: directory, requiresValidity: true, expectedTeamID: 23)
        await phi.restore()
        #expect(phi.value == nil && phi.validity == nil && !phi.isFresh)
        #expect(!(await phi.load(validityAt: { metadata }) { [2] }))
        #expect(phi.value == nil)
    }
    @Test @MainActor func deadlinesSurviveStoreAndDiskAndHideExpiredValues() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = LabStatsTestClock(), base = clock.date
        let validity = LabStatsValidity(generation: "7", season: BDLParse.season(base), fetched: base.addingTimeInterval(-120),
                                        freshUntil: base.addingTimeInterval(10), usableUntil: base.addingTimeInterval(30))
        let first = NBASection<[Int]>(key: "validity-regression", directory: directory, requiresValidity: true, now: { clock.date })
        #expect(await first.load(validityAt: { validity }) { [7] })
        #expect(first.isFresh && first.updated == validity.fetched)
        clock.date = base.addingTimeInterval(11)
        #expect(first.value == [7] && !first.isFresh)
        #expect(first.validityMessage == "Update delayed. Showing saved statistics.")
        let reopened = NBASection<[Int]>(key: "validity-regression", directory: directory, requiresValidity: true, now: { clock.date })
        await reopened.restore()
        #expect(reopened.value == [7] && reopened.validity == validity && reopened.updated == validity.fetched)
        #expect(!reopened.isFresh && reopened.validityMessage == first.validityMessage)
        #expect(!(await reopened.load { throw URLError(.notConnectedToInternet) }))
        #expect(reopened.value == [7])
        clock.date = base.addingTimeInterval(31)
        #expect(first.value == nil && reopened.value == nil)
        #expect(reopened.validityMessage == "Saved statistics expired. Refresh to try again.")
        let expired = NBASection<[Int]>(key: "validity-regression", directory: directory, requiresValidity: true, now: { clock.date })
        await expired.restore()
        #expect(expired.value == nil && !expired.isFresh)
        #expect(expired.validityMessage == reopened.validityMessage)
        let legacy = NBASection<[Int]>.Saved(date: clock.date, value: [999])
        await NBAFileCache(name: "nba-legacy-without-deadlines.json", directory: directory).write(try JSONEncoder().encode(legacy))
        let rejected = NBASection<[Int]>(key: "legacy-without-deadlines", directory: directory, requiresValidity: true, now: { clock.date })
        await rejected.restore()
        #expect(rejected.value == nil)
    }
    @Test func transportDiskFallbackAndProfilesCannotExtendExpiry() async throws {
        SharedStatsStub.reset()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clock = LabStatsTestClock()
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [SharedStatsStub.self]
        let api = APIClient(session: URLSession(configuration: config)), origin = URL(string: "https://expiry.fixture.invalid")!
        let transport = LabStatsTransport(origin: origin, api: api, directory: directory, now: { clock.date })
        let response = try await transport.request("/nba/v1/standings", force: false)
        let profile = try await transport.career(7, phase: .regular, force: false)
        #expect(response.validity != nil && profile.validity != nil)
        SharedStatsStub.reset(errorStatus: 503)
        clock.date = clock.date.addingTimeInterval(4000)
        let offline = LabStatsTransport(origin: origin, api: api, directory: directory, now: { clock.date })
        await #expect(throws: LabStatsError.self) { try await offline.request("/nba/v1/standings", force: false) }
        await #expect(throws: LabStatsError.self) { try await offline.career(7, phase: .regular, force: false) }
        #expect(profile.validity?.isUsable(at: clock.date) == false)
    }

}

private nonisolated final class SharedStatsStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var values: [URLRequest] = []
    nonisolated(unsafe) private static var expired = false
    nonisolated(unsafe) private static var pending = false
    nonisolated(unsafe) private static var errorStatus: Int?
    nonisolated(unsafe) private static var version = 1
    nonisolated(unsafe) private static var teamID = 2
    static var requests: [URLRequest] { lock.withLock { values } }
    static func reset(expiredScoreboard: Bool = false, pending: Bool = false, errorStatus: Int? = nil, version: Int = 1, teamID: Int = 2) {
        lock.withLock { values = []; expired = expiredScoreboard; Self.pending = pending; Self.errorStatus = errorStatus; Self.version = version; Self.teamID = teamID }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (expired,pending,errorStatus,version,teamID) = Self.lock.withLock { Self.values.append(request); return (Self.expired,Self.pending,Self.errorStatus,Self.version,Self.teamID) }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        func section(_ data: Any, old: Bool = false) -> [String: Any] {
            ["schemaVersion":1,"generation":String(version),"sport":"nba","team":String(teamID),"season":BDLParse.season(),"complete":true,
             "fetchStartedAt":f.string(from:Date().addingTimeInterval(-120)),
             "freshUntil":f.string(from:Date().addingTimeInterval(old ? -60 : 600)),
             "usableUntil":f.string(from:Date().addingTimeInterval(old ? -1 : 3600)),"data":data]
        }
        let path = request.url!.path
        let requestedID = Int(path.split(separator: "/").drop(while: { $0 != "players" }).dropFirst().first ?? "") ?? 7
        let player: [String: Any] = ["id":requestedID,"first_name":"Fixture","last_name":"Player","position":"G","team":["id":teamID]]
        var body: [String:Any]
        var status = errorStatus ?? 200
        if path.contains("/career/") {
            if pending { body = ["pending":true]; status = 202 }
            else {
                body = section(["seasons":requestedID == 8 ? [:] : [String(BDLParse.season()):["games":2,"teams":[teamID == 23 ? "PHI" : "BOS"],"counts":["pts":50],"missing":["reb"]]],
                    "updated":f.string(from:Date()),"latestCheckedSeason":BDLParse.season()])
                body["player"] = requestedID
                body["phase"] = path.hasSuffix("/playoffs") ? "playoffs" : "regular"
            }
        } else if path.hasSuffix("/bio") { body = section(player) }
        else { body = ["schemaVersion":1,"team":String(teamID),"season":BDLParse.season(),"sections":[
            "schedule":section([["id":1]]),"standings":section([["id":1]]),"scoreboard":section([["id":1]],old:expired),
            "leaders":section(["players":teamID == 23 ? [player,["id":8,"first_name":"No","last_name":"Statistics","position":"G","team":["id":23]]] : [player],"averages":[["player":player,"stats":["gp":10,"team_count":1,"pts":20 * version]]]])]] }
        let data = try! JSONSerialization.data(withJSONObject:body)
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:nil,headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data);client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private nonisolated final class LabStatsTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date()
    var date: Date { get { lock.withLock { value } } set { lock.withLock { value = newValue } } }
}
