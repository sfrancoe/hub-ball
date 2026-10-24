import Foundation
import Testing
@testable import Hub_Ball

private final class CompactBarFixtureBundle: NSObject {}

@Suite(.serialized) @MainActor struct CompactBarStoryTests {
    private func envelope() throws -> FeaturedStoryPreview.Envelope {
        let url = try #require(Bundle(for: CompactBarFixtureBundle.self).url(forResource: "compact-private-preview", withExtension: "json"))
        return try JSONDecoder().decode(FeaturedStoryPreview.Envelope.self, from: Data(contentsOf: url))
    }
    @Test func approvedBundleAndHistoricalLibrary() throws {
        let e = try envelope(), entry = try #require(e.manifest.entry), data = try #require(Data(base64Encoded: e.payloadBase64))
        #expect(StoryContract.hash(data) == "08f87d7e1095f1cb05992d6a0a4d223d8b2514f17bd4cb42d45f862f1d503ec4")
        #expect(e.manifest.minimumBuild == 132 && entry.minimumRendererVersion == 7 && e.qaOpeningReplay == true)
        guard case .trajectory(let story) = try StoryContract.decodeDocument(data, entry: entry) else { Issue.record("Expected chart"); return }
        let compact = try #require(story.compactBars)
        #expect(story.title == "Ohtani’s Two Month Slump" && story.minimumCapability == 7 && story.chart.durationSeconds == 2)
        #expect(compact.categories.map(\.label) == ["Below 95 mph", "95+ mph"])
        #expect(story.chart.series.map { $0.points.map(\.y) } == [[297,280],[210,36]])
        #expect(compact.categories.map { [$0.before.hits,$0.before.atBats,$0.after.hits,$0.after.atBats] } == [[107,360,13,62],[26,93,1,28]])
        #expect(Set(FeaturedStoryPreview.additionalLibraryItems.map { $0.entry.id }).isSuperset(of: ["pages-two-of-twenty-six", "ohtani-trouble-with-heat-oct14"]))
    }
    @Test func exactFormattingAndBoundedGrowth() {
        #expect([0.0,36,210,297,1000].map(TrajectoryStory.CompactBars.averageLabel) == [".000",".036",".210",".297","1.000"])
        #expect(TrajectoryStory.CompactBars.growth(elapsed: -2,duration:2) == 0)
        #expect(TrajectoryStory.CompactBars.growth(elapsed: 1,duration:2) == 0.875)
        #expect(TrajectoryStory.CompactBars.growth(elapsed: 2,duration:2) == 1)
        #expect(TrajectoryStory.CompactBars.growth(elapsed: 20,duration:2) == 1)
        #expect(TrajectoryStory.CompactBars.growth(elapsed: 0,duration:2,reducedMotion:true) == 1)
    }
    @Test func rejectsFalseCapabilityAndIncorrectCounts() throws {
        let e = try envelope(), entry = try #require(e.manifest.entry), data = try #require(Data(base64Encoded:e.payloadBase64))
        var metadata = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String:Any])
        metadata["minimumRendererVersion"] = 6
        let falseEntry = try JSONDecoder().decode(StoryEntry.self, from: JSONSerialization.data(withJSONObject:metadata))
        do { _ = try StoryContract.decodeDocument(data,entry:falseEntry); Issue.record("Accepted capability 6") } catch {}
        var object = try #require(JSONSerialization.jsonObject(with:data) as? [String:Any])
        var compact = try #require(object["compactBars"] as? [String:Any])
        var categories = try #require(compact["categories"] as? [[String:Any]])
        categories[0]["before"] = ["hits":108,"atBats":360];compact["categories"] = categories;object["compactBars"] = compact
        let malformed = try JSONDecoder().decode(TrajectoryStory.self,from:JSONSerialization.data(withJSONObject:object))
        do { try malformed.validate(); Issue.record("Accepted mismatched count") } catch {}
    }
}
