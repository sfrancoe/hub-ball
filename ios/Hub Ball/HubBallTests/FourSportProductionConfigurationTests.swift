import Foundation
import Testing
@testable import Hub_Ball

@Suite("Original-app shared-stat configuration")
struct FourSportProductionConfigurationTests {
    @Test func productionDeliveryRequiresTheOriginalIdentityAndAPlainValidOrigin() {
        #expect(HubStatsConfiguration.enabledFor(bundleIdentifier: "com.sfrancoe.HubBall", sharedOrigin: "https://stats.example.com"))
        for bundle in [nil, "com.sfrancoe.HubBall.NBALab", "com.sfrancoe.HubBall.StatsPilot", "other.app"] as [String?] {
            #expect(!HubStatsConfiguration.enabledFor(bundleIdentifier: bundle, sharedOrigin: "https://stats.example.com"))
        }
        for origin in [nil, "", "https://user:secret@stats.example.com", "https://stats.example.com/path", "https://stats.example.com?key=value", "https://stats.example.com#fragment", "http://stats.example.com"] as [String?] {
            #expect(!HubStatsConfiguration.enabledFor(bundleIdentifier: "com.sfrancoe.HubBall", sharedOrigin: origin))
        }
    }

    @Test func originalIdentityCannotReadOrStorePrivateLabCredentials() {
        #expect(Bundle.main.bundleIdentifier == "com.sfrancoe.HubBall")
        #expect(BDLCredential.read() == nil)
        #expect(throws: BDLError.self) { try BDLCredential.save("local-test-value-never-stored") }
        #expect(!LabStatsConfiguration.enabled)
    }
}
