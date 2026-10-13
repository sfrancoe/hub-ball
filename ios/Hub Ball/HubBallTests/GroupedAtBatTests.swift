import Foundation
import Testing
@testable import Hub_Ball

private final class GroupedFixtureBundle: NSObject {}
@Suite(.serialized) @MainActor struct GroupedAtBatTests {
    func bytes() throws -> Data {
        let bundle = Bundle(for: GroupedFixtureBundle.self)
        let url = try #require(bundle.url(forResource: "grouped-at-bats", withExtension: "json") ?? bundle.url(forResource: "grouped-at-bats", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }
    func entry(_ data: Data, capability: Int = 6) -> StoryEntry {
        StoryEntry(id:"pages-two-of-twenty-six",revision:StoryContract.hash(data),title:"One man. Both hits.",summary:"Pages 2 for 3; other Dodgers 0 for 23.",fallback:"Two hits in 26 at-bats with runners in scoring position, through October 12.",publishedAt:"2026-10-13T12:40:12Z",teamIDs:[119],renderer:"grouped-unit-grid",rendererVersion:1,minimumRendererVersion:capability)
    }
    func story() throws -> GroupedAtBatStory {
        let b = try bytes();guard case .groupedGrid(let value) = try StoryContract.decodeDocument(b,entry:entry(b)) else { throw StoryContentError.invalid };return value
    }
    @Test func exactCountsAndApprovedGeometry() throws {
        let s = try story();#expect(s.totalAtBats == 26 && s.totalHits == 2)
        #expect(s.groups[0].hitlessAtBats == 1 && s.groups[1].hitlessAtBats == 23)
        let layout = GroupedAtBatStory.Layout(groups:s.groups)
        #expect(layout.tops == [22,217] && layout.height == 585 && layout.captionY == 560)
        #expect(layout.tileY(group:0,index:0) == 73 && layout.tileY(group:1,index:0) == 310)
        #expect(layout.tileY(group:1,index:22) == 456 && layout.tileX(index:7) == 519 && layout.tileX(index:16) == 29)
    }
    @Test func phasedRevealAndPayoffBoundaries() throws {
        let s = try story(), pages = s.groups[0], others = s.groups[1]
        #expect(pages.revealed(at:0) == 0 && others.revealed(at:1) == 0)
        #expect(others.revealed(at:5.29) == 22 && others.revealed(at:5.3) == 23)
        #expect(pages.revealed(at:5.5) == 0 && pages.revealed(at:7.99) == 2 && pages.revealed(at:8) == 3)
        #expect(!s.payoffVisible(at:7.99) && s.payoffVisible(at:8))
        #expect(pages.revealed(at:.nan) == 0 && others.revealed(at:.infinity) == 0 && pages.revealed(at:-100) == 0)
    }
    @Test func reusableGroupsKeepTilesBelowHitTotals() throws {
        let s = try story()
        let larger = GroupedAtBatStory.Group(id:"larger",label:"Larger group",atBats:8,hits:2,revealStartSeconds:1,revealEndSeconds:5)
        let layout = GroupedAtBatStory.Layout(groups:[larger,s.groups[1]])
        #expect(layout.tileOffsets[0] == 93 && layout.tileY(group:0,index:7) == 115)
        #expect(layout.tileY(group:1,index:0) > layout.tileY(group:0,index:7) + 57)
        #expect(entry(try bytes()).actionLabel == "WATCH THE CHART")
    }
    @Test func installed129CapabilityCannotRunTilesAndFalseMinimumIsRejected() throws {
        let b = try bytes(), e = entry(b)
        #expect(!e.isSupported(by:5) && e.isSupported(by:6))
        #expect(throws:(any Error).self) { try StoryContract.decodeDocument(b,entry:entry(b,capability:5)) }
        let m = FeaturedStoryManifest(schemaVersion:1,enabled:true,revision:"tiles-fixture",publishedAt:"2026-10-13T12:40:12Z",notBefore:"2026-10-13T00:00:00Z",expiresAt:"2026-10-14T00:00:00Z",minimumBuild:1,entry:e)
        let now = ISO8601DateFormatter().date(from:"2026-10-13T14:00:00Z")!
        #expect(!m.eligible(build:129,capability:5,now:now) && m.eligible(build:129,capability:6,now:now))
    }
    @Test(arguments:["negative","too-many-hits","huge","overlap","unit","duration","url","duplicate"])
    func invalidContentFailsClosed(_ kind:String) throws {
        var object = try #require(JSONSerialization.jsonObject(with:bytes()) as? [String:Any])
        var groups = try #require(object["groups"] as? [[String:Any]])
        switch kind {
        case "negative": groups[0]["atBats"] = -1
        case "too-many-hits": groups[0]["hits"] = 4
        case "huge": groups[0]["atBats"] = Int.max;groups[1]["atBats"] = Int.max
        case "overlap": groups[0]["revealStartSeconds"] = 4
        case "unit": object["unit"] = "out"
        case "duration": object["durationSeconds"] = 30
        case "url": var sources = object["sources"] as! [[String:Any]];sources[0]["url"] = "javascript:bad";object["sources"] = sources
        default: groups[1]["id"] = groups[0]["id"]
        }
        object["groups"] = groups
        let bad = try JSONSerialization.data(withJSONObject:object)
        #expect(throws:(any Error).self) { try StoryContract.decodeDocument(bad,entry:entry(bad)) }
    }
    @Test func cacheRoundTripKeepsExactDocumentAndHash() throws {
        let b = try bytes(), e = entry(b), cached = CachedStory(entry:e,data:b)
        let restored = try JSONDecoder().decode(CachedStory.self,from:JSONEncoder().encode(cached))
        guard case .groupedGrid(let s) = try restored.decoded() else { Issue.record("Wrong cached renderer");return }
        #expect(s.totalHits == 2 && s.totalAtBats == 26 && restored.data == b)
        #expect(throws:(any Error).self) { try StoryContract.decodeDocument(b+Data([32]),entry:e) }
    }
    @Test func reduceMotionReplayAndBackgroundTimeUseExistingClock() throws {
        let s = try story();var clock = TrajectoryPlayback()
        clock.start(now:10,reducedMotion:true,duration:s.durationSeconds)
        #expect(s.groups.allSatisfy { $0.revealed(at:clock.time(now:10,duration:10)) == $0.atBats })
        clock.start(now:20,reducedMotion:false,duration:10);#expect(s.groups[0].revealed(at:clock.time(now:20,duration:10)) == 0)
        clock.pause(now:25,duration:10);clock.resume(now:125,duration:10)
        #expect(clock.time(now:125,duration:10) == 5)
    }
}
