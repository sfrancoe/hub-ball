import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct NBASharedStreakTests {
    private func provider(fail: Bool = false) -> (BDLProvider, URL, HubStatsTransport) {
        StreakProtocol.reset(fail: fail)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StreakProtocol.self]
        let transport = HubStatsTransport(origin: URL(string: "https://streak.fixture.invalid")!,
                                         api: APIClient(session: URLSession(configuration: configuration)), directory: directory)
        return (BDLProvider(client: BDLClient(directory: directory, credential: { nil }, shared: transport)), directory, transport)
    }
    @Test func staticSchedulesSupplyStreaksAndAreReusedUntilRefresh() async throws {
        let (provider, directory, service) = provider()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = try await service.refreshScreen("v1/nba/seasons/2026/standings.json")
        let rows = try await HubStatsTransport.$currentScreen.withValue(document) {
            try await provider.standings(force: true)
        }
        let boston = try #require(rows.first { $0.id == "2" })
        #expect(boston.streak != "—")
        #expect(rows.count == 30)
        let requests = StreakProtocol.requests
        #expect(requests.filter { $0.contains("/teams/") }.count == 30)
        #expect(!requests.contains { $0.contains("fantasy") || $0.contains("balldontlie") })
        _ = try await provider.standings(force: false)
        #expect(StreakProtocol.requests.filter { $0.contains("/teams/") }.count == 30)
        _ = try await provider.standings(force: true)
        #expect(StreakProtocol.requests.filter { $0.contains("/teams/") }.count == 60)
    }
    @Test func unavailableHistoryKeepsStandingsWithoutInventingStreak() async throws {
        let (provider, directory, _) = provider(fail: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rows = try await provider.standings(force: true)
        #expect(rows.count == 30)
        #expect(rows.allSatisfy { $0.streak == "—" })
    }
}

private final class StreakToken: NSObject {}
private nonisolated final class StreakProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var paths: [String] = []
    nonisolated(unsafe) private static var fail = false
    static var requests: [String] { lock.withLock { paths } }
    static func reset(fail: Bool) { lock.withLock { paths = []; Self.fail = fail } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        do {
            let url = request.url!, path = url.path
            let unavailable = Self.lock.withLock { Self.paths.append(path); return Self.fail && path.contains("/teams/") }
            let screen = path.components(separatedBy: "/2026/").last!.replacingOccurrences(of: ".json", with: "")
            let isStandings = screen == "standings"
            let fixture = isStandings ? "standings" : "schedule"
            let file = Bundle(for: StreakToken.self).url(forResource: "bdl-" + fixture, withExtension: "json")!
            let document = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
            let all = document["data"] as! [[String: Any]]
            let providerID = screen.split(separator: "/").dropFirst().first.flatMap { Int($0) }
            let rows = isStandings ? all : all.filter {
                ($0["home_team"] as? [String: Any])?["id"] as? Int == providerID ||
                ($0["visitor_team"] as? [String: Any])?["id"] as? Int == providerID
            }
            let now = Date(), format = ISO8601DateFormatter()
            format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let resource = isStandings ? "standings" : "teams/\(providerID!)/schedule"
            let section: [String: Any] = ["schemaVersion": 1, "complete": true, "sport": "nba", "season": 2026,
                "resource": resource, "generation": "1", "fetchStartedAt": format.string(from: now.addingTimeInterval(-1)),
                "freshUntil": format.string(from: now.addingTimeInterval(600)), "usableUntil": format.string(from: now.addingTimeInterval(3600)), "data": rows]
            let body: [String: Any] = ["schemaVersion": 1, "sport": "nba", "season": 2026, "screen": screen,
                "generatedAt": format.string(from: now), "sections": [resource: section]]
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: unavailable ? 503 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: body))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}
