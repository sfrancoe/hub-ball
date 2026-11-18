import CryptoKit
import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) struct LabPlayerProfileTests {
    @Test func selectionsPreserveSportAndRejectWrongOrInvalidIDs() throws {
        for sport in LabSport.allCases {
            let prefix = sport == .nba ? "bdl-" : "bdl-\(sport.key)-"
            func selection(_ id: String) -> LabPlayerSelection {
                .init(row: .init(athleteID: id, teamID: "MULTI", name: "Player", stats: [:]), sport: sport)
            }
            #expect(try selection(prefix + "7").providerID() == 7)
            #expect(selection(prefix + "7").id == "\(sport.key):\(prefix)7")
            #expect(selection(prefix + "7").teamID == "MULTI")
            for invalid in [prefix + "0", prefix + "-7", prefix + "name", "espn-7", "bdl-other-7"] {
                #expect(throws: BDLError.self) { try selection(invalid).providerID() }
            }
        }
    }
    @Test func biographyLookupsUseInjectedLeagueClientsAndValidateReturnedIdentity() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProfileNoNetwork.self]
        let transport = URLSession(configuration: configuration)
        defer { transport.invalidateAndCancel() }
        let client = BDLClient(api: APIClient(session: transport), spacing: 0, directory: folder, credential: { "fixture" })
        func save(_ route: String, _ json: String) async throws {
            let hash = SHA256.hash(data: Data(route.utf8)).map { String(format: "%02x", $0) }.joined()
            await NBAFileCache(name: "nba-bdl-raw-\(hash).json", directory: folder)
                .write(try JSONEncoder().encode(BDLReceipt(data: Data(json.utf8), date: .now)))
        }
        let person = #"{"id":7,"first_name":"League","last_name":"Player","full_name":"League Player"}"#
        for sport in ["nba", "nfl", "mlb"] {
            try await save("/\(sport)/v1/players/7", "{\"data\":\(person)}")
            try await save("/\(sport)/v1/players/8", "{\"data\":\(person)}")
        }
        try await save("/nhl/v1/players?player_ids[]=7&per_page=100", "{\"data\":[\(person)],\"meta\":{}}")
        try await save("/nhl/v1/players?player_ids[]=8&per_page=100", "{\"data\":[\(person)],\"meta\":{}}")
        let nba = BDLPlayers(client: client, directory: folder)
        let nfl = NFLPlayers(client: client, directory: folder)
        let mlb = MLBPlayers(client: client, directory: folder)
        let nhl = NHLPlayers(client: client, directory: folder)
        #expect(try await nba.player(7).name == "League Player")
        #expect(try await nfl.player(7).name == "League Player")
        #expect(try await mlb.player(7).name == "League Player")
        #expect(try await nhl.player(7).name == "League Player")
        await #expect(throws: BDLError.self) { try await nba.player(8) }
        await #expect(throws: BDLError.self) { try await nfl.player(8) }
        await #expect(throws: BDLError.self) { try await mlb.player(8) }
        await #expect(throws: BDLError.self) { try await nhl.player(8) }
        await #expect(throws: BDLError.self) { try await nba.player(0) }
    }
}

private nonisolated final class ProfileNoNetwork: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)) }
    override func stopLoading() {}
}
