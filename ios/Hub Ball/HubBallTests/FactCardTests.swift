import Foundation
import Testing
@testable import Hub_Ball

private final class FactFixtureBundle: NSObject {}
@Suite(.serialized) @MainActor struct FactCardTests {
    private let now = ISO8601DateFormatter().date(from: "2026-10-24T13:00:00Z")!
    private func seed() throws -> FeaturedStorySnapshot {
        let url = try #require(Bundle(for: FactFixtureBundle.self).url(forResource: "fact-card-preview", withExtension: "json"))
        let envelope = try JSONDecoder().decode(FeaturedStoryPreview.Envelope.self, from: Data(contentsOf: url))
        return FeaturedStorySnapshot(manifest: envelope.manifest, payload: try #require(Data(base64Encoded: envelope.payloadBase64)), savedAt: now)
    }
    private func entry(_ old: StoryEntry, revision: String? = nil, capability: Int = 8) -> StoryEntry {
        StoryEntry(id:old.id,revision:revision ?? old.revision,title:old.title,summary:old.summary,fallback:old.fallback,publishedAt:old.publishedAt,teamIDs:old.teamIDs,renderer:old.renderer,rendererVersion:old.rendererVersion,minimumRendererVersion:capability)
    }
    private func preferences() -> UserDefaults { UserDefaults(suiteName:"fact-tests-"+UUID().uuidString)! }
    private func cache() -> FeaturedStoryCache { FeaturedStoryCache(directory:FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)) }
    @Test func approvedProseAndCompatibility() throws {
        let value=try seed(), metadata=try #require(value.manifest.entry)
        guard case .fact(let story)=try value.document(build:133,now:now) else { Issue.record("Expected fact card");return }
        #expect(story.headline=="103.5 mph." && story.subheadline=="On his first pitch.")
        #expect(story.body=="Jacob Misiorowski threw the fastest World Series pitch in the tracking era, topping Aroldis Chapman’s 103.2 mph in 2016.")
        #expect(story.footnote=="Pitch tracking began in 2008." && story.sources.count==2)
        #expect(metadata.actionLabel=="READ THE FACT" && metadata.isSupported(by:8))
        #expect(!metadata.isSupported(by:6) && !metadata.isSupported(by:7))
        #expect(!value.manifest.eligible(build:130,capability:6,now:now))
        #expect(throws:(any Error).self) { _=try value.document(build:130,now:now) }
        #expect(throws:(any Error).self) { _=try StoryContract.decodeDocument(value.payload,entry:entry(metadata,capability:7)) }
    }
    @Test func rejectsHiddenPlaybackBadTextAndUnsafeSources() throws {
        let value=try seed(), metadata=try #require(value.manifest.entry)
        let original=try #require(JSONSerialization.jsonObject(with:value.payload) as? [String:Any])
        let changes:[[String:Any]]=[["chart":["kind":"bar"]],["durationSeconds":10],["body":""],["body":String(repeating:"x",count:801)],["rendererVersion":2],["sources":[]]]
        for change in changes {
            var object=original;object.merge(change){_,new in new};let data=try JSONSerialization.data(withJSONObject:object)
            #expect(throws:(any Error).self) { _=try StoryContract.decodeDocument(data,entry:entry(metadata,revision:StoryContract.hash(data))) }
        }
        var object=original;var sources=try #require(object["sources"] as? [[String:Any]])
        sources[0]["url"]="javascript:alert(1)";object["sources"]=sources
        let bad=try JSONSerialization.data(withJSONObject:object)
        #expect(throws:(any Error).self) { _=try StoryContract.decodeDocument(bad,entry:entry(metadata,revision:StoryContract.hash(bad))) }
        #expect(throws:(any Error).self) { _=try StoryContract.decodeDocument(value.payload,entry:entry(metadata,revision:String(repeating:"a",count:64))) }
    }
    @Test func dismissalSurvivesUpgradeRevisionAndRollback() throws {
        let metadata=try #require(seed().manifest.entry), defaults=preferences()
        defaults.set(["same-teams-opposite-sweep"],forKey:FeaturedStoryLaunch.acknowledgementKey)
        var launch=FeaturedStoryLaunch(defaults:defaults)
        #expect(launch.acknowledged("same-teams-opposite-sweep"))
        #expect(launch.offer(completedOnboarding:true,busy:false,entry:metadata) != nil)
        launch.acknowledge(metadata.id)
        var cold=FeaturedStoryLaunch(defaults:defaults)
        #expect(cold.offer(completedOnboarding:true,busy:false,entry:entry(metadata,revision:String(repeating:"b",count:64)))==nil)
        var rollback=FeaturedStoryLaunch(defaults:defaults)
        #expect(rollback.offer(completedOnboarding:true,busy:false,entry:metadata)==nil)
        #expect(defaults.stringArray(forKey:FeaturedStoryLaunch.acknowledgementKey)==["same-teams-opposite-sweep",metadata.id])
    }
    @Test func unansweredMayReofferAndBusyCannotConsumeIt() throws {
        let metadata=try #require(seed().manifest.entry), defaults=preferences()
        var launch=FeaturedStoryLaunch(defaults:defaults)
        #expect(launch.offer(completedOnboarding:false,busy:false,entry:metadata)==nil)
        #expect(launch.offer(completedOnboarding:true,busy:true,entry:metadata)==nil)
        #expect(launch.offer(completedOnboarding:true,busy:false,entry:metadata) != nil)
        var cold=FeaturedStoryLaunch(defaults:defaults)
        #expect(cold.offer(completedOnboarding:true,busy:false,entry:metadata) != nil)
    }
    @Test func verifiedCacheAndAuthoritativeExpiry() async throws {
        let value=try seed(), slot=cache(), clock=now
        await slot.save(value)
        let offline=FeaturedStoryStore(cache:slot,build:133,clock:{clock},fetch:{_,_ in throw URLError(.notConnectedToInternet)},preview:nil)
        await offline.prepare();#expect(offline.selected()?.entry.id==value.manifest.entry?.id)
        let expired=FeaturedStoryStore(cache:slot,build:133,clock:{clock.addingTimeInterval(8*86400)},fetch:{_,_ in throw URLError(.notConnectedToInternet)},preview:nil)
        await expired.prepare();#expect(expired.selected()==nil)
    }
    @Test func oldBuildSkipsBeforeDownloadingFactPayload() async throws {
        let value=try seed(), clock=now, bytes=try JSONEncoder().encode(value.manifest)
        let old=FeaturedStoryStore(cache:cache(),build:130,clock:{clock},fetch:{url,_ in
            #expect(url.lastPathComponent=="featured-v1.json");return bytes
        },preview:nil)
        await old.prepare();#expect(old.selected()==nil)
    }
    @Test func priorGridAndCompactLibraryRemainValid() throws {
        let items=FeaturedStoryPreview.additionalLibraryItems
        #expect(items.contains{$0.entry.id=="pages-two-of-twenty-six"})
        #expect(items.contains{$0.entry.id=="ohtani-compact-local" && $0.entry.title=="Ohtani’s Two Month Slump"})
        #expect(ClevelandLaunchStory.item != nil)
        for item in items { #expect(item.entry.isSupported) }
    }
    @Test func expiredExternal130CacheCannotReplaceNewFactSeed() async throws {
        let value=try seed(), slot=cache(), clock=now, defaults=preferences()
        let url=try #require(Bundle(for:FactFixtureBundle.self).url(forResource:"griffin-private-preview",withExtension:"json"))
        let old=try JSONDecoder().decode(FeaturedStoryPreview.Envelope.self,from:Data(contentsOf:url))
        let oldPayload=try #require(Data(base64Encoded:old.payloadBase64))
        let oldDate=try #require(ISO8601DateFormatter().date(from:old.manifest.publishedAt))
        await slot.save(FeaturedStorySnapshot(manifest:old.manifest,payload:oldPayload,savedAt:oldDate))
        defaults.set(true,forKey:"hubFeaturedPreviewRetired/scott-preview-compact-ohtani-build132")
        let upgraded=FeaturedStoryStore(cache:slot,build:133,clock:{clock},fetch:{_,_ in throw URLError(.notConnectedToInternet)},preview:value,previewDefaults:defaults)
        await upgraded.prepare()
        let selected=try #require(upgraded.selected())
        #expect(selected.entry.id==value.manifest.entry?.id && selected.entry.revision==value.manifest.entry?.revision)
        guard case .fact=selected.document else { Issue.record("Expired130 cache replaced fact seed");return }
    }
    @Test func newerVerifiedRevisionWinsColdCacheAndStaysPinned() async throws {
        let value=try seed(), slot=cache(), clock=now, metadata=try #require(value.manifest.entry)
        var object=try #require(JSONSerialization.jsonObject(with:value.payload) as? [String:Any])
        object["body"]="A reviewed newer factual revision."
        let bytes=try JSONSerialization.data(withJSONObject:object), revised=entry(metadata,revision:StoryContract.hash(bytes))
        let manifest=FeaturedStoryManifest(schemaVersion:1,enabled:true,revision:"newer-reviewed-fact",publishedAt:"2026-10-24T12:50:00Z",notBefore:"2026-10-24T12:40:00Z",expiresAt:"2026-10-25T12:40:00Z",minimumBuild:133,entry:revised)
        await slot.save(FeaturedStorySnapshot(manifest:manifest,payload:bytes,savedAt:clock))
        let cold=FeaturedStoryStore(cache:slot,build:133,clock:{clock},fetch:{_,_ in throw URLError(.notConnectedToInternet)},preview:value,previewDefaults:preferences())
        await cold.prepare()
        let pinned=try #require(cold.selected())
        #expect(pinned.entry.revision==revised.revision)
        guard case .fact(let story)=pinned.document else { Issue.record("Wrong cached renderer");return }
        #expect(story.body=="A reviewed newer factual revision.")
        var ack=FeaturedStoryLaunch(defaults:preferences())
        #expect(ack.offer(completedOnboarding:true,busy:false,entry:pinned.entry) != nil)
        ack.acknowledge(pinned.entry.id)
        #expect(pinned.entry.revision==revised.revision && story.body=="A reviewed newer factual revision.")
    }

}
