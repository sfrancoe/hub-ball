import Foundation
import Testing
@testable import Hub_Ball

private final class PrivateOpeningFixtureBundle: NSObject {}
@Suite(.serialized) @MainActor struct PrivateOpeningQATests {
    @Test func ordinaryLaunchCannotEnterDemoMode() {
        let ordinary = PostseasonLaunchFlow(); ordinary.beginRehearsal()
        #expect(ordinary.phase == .idle && ordinary.target == nil)
    }
    @Test func optedInDemoHasNoReleaseCandidateAndDoesNotChangeSnoozes() throws {
        let name = "qa-isolation-" + UUID().uuidString, defaults = try #require(UserDefaults(suiteName: name))
        defaults.set(123.0, forKey: "hubBetaUpdateSnooze/existing")
        let before = defaults.persistentDomain(forName: name)
        let updates = BetaUpdateStore(installed: InstalledBeta(version:"1.1",build:129,os:"26.5",deviceFamily:"iphone"),defaults:defaults,eligibility:{ true },fetch:{ throw URLError(.notConnectedToInternet) })
        let flow = PostseasonLaunchFlow(allowsRehearsal:true); flow.beginRehearsal()
        #expect(flow.phase == .notice && flow.target == nil)
        flow.dismissNotice(updates:updates); #expect(flow.phase == .ready)
        flow.didPresentStory();flow.storyDismissed(); #expect(flow.phase == .finished)
        #expect((defaults.persistentDomain(forName:name) as NSDictionary?) == (before as NSDictionary?))
        defaults.removePersistentDomain(forName:name)
    }
    @Test func privateFlagIsLocalSeedOnlyAndDoesNotEraseStableAcknowledgements() throws {
        let url = try #require(Bundle(for: PrivateOpeningFixtureBundle.self).url(forResource:"compact-private-preview",withExtension:"json"))
        let bytes = try Data(contentsOf:url), envelope = try JSONDecoder().decode(FeaturedStoryPreview.Envelope.self,from:bytes)
        let payload = try #require(Data(base64Encoded:envelope.payloadBase64)), entry = try #require(envelope.manifest.entry)
        let now = ISO8601DateFormatter().date(from:"2026-10-12T20:00:00Z")!
        let seed = FeaturedStorySnapshot(manifest:envelope.manifest,payload:payload,savedAt:now,qaOpeningReplay:true)
        let scoped = UserDefaults(suiteName:"qa-ack-"+UUID().uuidString)!
        var normal = FeaturedStoryLaunch(defaults:scoped); normal.acknowledge(entry.id)
        let cache = FeaturedStoryCache(directory:FileManager.default.temporaryDirectory.appending(path:UUID().uuidString))
        let preview = FeaturedStoryStore(cache:cache,build:129,clock:{ now },fetch:{ _,_ in throw URLError(.notConnectedToInternet) },preview:seed)
        #expect(preview.privateOpeningRehearsalEnabled)
        #expect(normal.acknowledged(entry.id))
        var cold = FeaturedStoryLaunch(defaults:scoped)
        #expect(cold.offer(completedOnboarding:true,busy:false,entry:entry)==nil)
        let normalStore = FeaturedStoryStore(cache:cache,build:129,clock:{ now },fetch:{ _,_ in throw URLError(.notConnectedToInternet) },preview:nil)
        #expect(!normalStore.privateOpeningRehearsalEnabled)
    }
    @Test func historicalGriffinExpiryAndApprovedPayloadAreUnchanged() throws {
        let url = try #require(Bundle(for:PrivateOpeningFixtureBundle.self).url(forResource:"griffin-private-preview",withExtension:"json"))
        let envelope = try JSONDecoder().decode(FeaturedStoryPreview.Envelope.self,from:Data(contentsOf:url))
        #expect(envelope.manifest.expiresAt == "2026-10-13T00:00:00Z")
        #expect(envelope.manifest.entry?.revision == "3b898e555f41a1c36c9113f171c2d034d83639fe43ebeec52a04735347ae7174")
        #expect(envelope.qaOpeningReplay == true)
        let payload = try #require(Data(base64Encoded:envelope.payloadBase64)), entry = try #require(envelope.manifest.entry)
        guard case .trajectory(let story) = try StoryContract.decodeDocument(payload,entry:entry) else { Issue.record("Wrong renderer");return }
        #expect(story.presentation?.hookIsCurrent(now:ISO8601DateFormatter().date(from:"2026-10-13T00:00:00Z")!) == false)
    }
    @Test func privatePagesBundleMatchesReviewedPayloadAndBuildScope() throws {
        let url = try #require(Bundle.main.url(forResource:"featured-preview-library",withExtension:"json"))
        let envelopes = try JSONDecoder().decode([FeaturedStoryPreview.Envelope].self,from:Data(contentsOf:url))
        let envelope = try #require(envelopes.first { $0.manifest.entry?.id == "pages-two-of-twenty-six" })
        let payload = try #require(Data(base64Encoded:envelope.payloadBase64)), entry = try #require(envelope.manifest.entry)
        let fixture = try #require(Bundle(for:PrivateOpeningFixtureBundle.self).url(forResource:"grouped-at-bats",withExtension:"json"))
        #expect(payload == (try Data(contentsOf:fixture)))
        #expect(envelope.qaOpeningReplay == true && envelope.manifest.minimumBuild == 130)
        #expect(entry.id == "pages-two-of-twenty-six" && entry.minimumRendererVersion == 6)
        #expect(envelope.manifest.expiresAt == "2026-10-14T00:00:00Z")
        let now = try #require(ISO8601DateFormatter().date(from:envelope.manifest.publishedAt))
        let saved = FeaturedStorySnapshot(manifest:envelope.manifest,payload:payload,savedAt:now,qaOpeningReplay:true)
        guard case .groupedGrid(let story) = try saved.document(build:130,now:now) else { Issue.record("Wrong private renderer");return }
        #expect(story.totalAtBats == 26 && story.totalHits == 2)
        #expect(!envelope.manifest.eligible(build:129,capability:5,now:now))
    }
}
