#if HUB_NBA_PROTOTYPE
import Foundation
import Testing
@testable import Hub_Ball

private final class MLBSnapshotProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [URL] = []
    nonisolated(unsafe) private static var failure = false
    static var requests: [URL] { lock.withLock { seen } }
    static func reset(failing: Bool = false) { lock.withLock { seen = []; failure = failing } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let failing = Self.lock.withLock { Self.seen.append(url); return Self.failure }
        let response = HTTPURLResponse(url: url, statusCode: failing ? 503 : 200,
                                       httpVersion: nil, headerFields: nil)!
        let payload = #"{"generated_at":"2026-11-08T12:00:00Z","source":"fixture","source_url":"https://x.com/i/lists/123","recent":[{"id":"1","text":"Saved post","url":"https://x.com/example/status/1","published":"2026-11-08T11:00:00Z","likes":3,"author":"Example","handle":"example"}],"popular":[]}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) @MainActor
struct XPostsStoreTests {
    private func api() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MLBSnapshotProtocol.self]
        return APIClient(session: URLSession(configuration: configuration))
    }

    @Test func everyTeamLoadsOnlyItsStaticSnapshot() async {
        MLBSnapshotProtocol.reset()
        let client = api()
        for team in HubTeam.allCases {
            let store = XPostsStore(team: team, api: client)
            await store.load()
            #expect(store.feed?.recent.first?.id == "1")
            #expect(store.errorMessage == nil)
        }
        #expect(MLBSnapshotProtocol.requests == HubTeam.allCases.map {
            AppBackend.dataURL("x-posts.json", team: $0)
        })
        #expect(MLBSnapshotProtocol.requests.allSatisfy {
            $0.lastPathComponent == "x-posts.json" && $0.query == nil
        })
        #expect(AppBackend.dataURL("x-posts.json", team: .boston).path.hasSuffix("/x-posts.json"))
        #expect(!AppBackend.dataURL("x-posts.json", team: .boston).path.contains("/redsox/"))
        for team in HubTeam.allCases where team != .boston {
            #expect(AppBackend.dataURL("x-posts.json", team: team).path.hasSuffix("/\(team.dataDirectory)/x-posts.json"))
        }
    }

    @Test func failureRetainsLastGoodSnapshot() async {
        MLBSnapshotProtocol.reset()
        let store = XPostsStore(team: .boston, api: api())
        await store.load()
        MLBSnapshotProtocol.reset(failing: true)
        await store.load()
        #expect(store.feed?.recent.first?.id == "1")
        #expect(store.errorMessage != nil)
        #expect(!store.isLoading)
        #expect(MLBSnapshotProtocol.requests.count == 1)
    }

    @Test func popularityUsesActualLast24HoursAndPreservesSnapshotMetadata() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func post(_ id: String, _ offset: TimeInterval, _ likes: Int) -> XPost {
            XPost(id: id, text: "Fixture", url: "https://x.com/example/status/\(id)",
                  published: now.addingTimeInterval(offset).ISO8601Format(), likes: likes,
                  author: "Example", handle: "example", avatar: "", media: "",
                  quotedText: "", quotedAuthor: "", quotedHandle: "")
        }
        let recent = [post("stale", -90_000, 100)]
        let input = XFeed(generatedAt: "2026-11-08T12:00:00Z", source: "fixture",
                          sourceUrl: "https://x.com/i/lists/123", recent: recent,
                          popular: [post("low", -60, 1), post("old", -86_401, 500),
                                    post("future", 60, 600), post("boundary", -86_400, 3),
                                    post("new", -30, 3)])
        let output = XPostsStore.labSnapshot(input, now: now)
        #expect(output.popular.map(\.id) == ["new", "boundary", "low"])
        #expect(output.recent.map(\.id) == ["stale"])
        #expect(output.generatedAt == input.generatedAt)
        #expect(output.sourceUrl == input.sourceUrl)
        #expect(output.source == input.source)
        #expect(XPostsStore.labSnapshot(input, now: now.addingTimeInterval(90_000)).popular.isEmpty)
    }
}
#endif
