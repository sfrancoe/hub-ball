import Foundation
import Testing
@testable import Hub_Ball

@Suite(.serialized) @MainActor struct PrivateOhtaniPreviewTests {
    private func envelope() throws -> FeaturedStoryPreview.Envelope {
        let url = try #require(Bundle.main.url(forResource: "featured-preview-library", withExtension: "json"))
        let envelopes = try JSONDecoder().decode([FeaturedStoryPreview.Envelope].self, from: Data(contentsOf: url))
        return try #require(envelopes.first { $0.manifest.entry?.id == "ohtani-trouble-with-heat-oct14" })
    }
    @Test func exactReviewedPayloadUsesRecentSpeedGroupsAndKeepsPriorPreviews() throws {
        let e = try envelope(), entry = try #require(e.manifest.entry), payload = try #require(Data(base64Encoded: e.payloadBase64))
        #expect(StoryContract.hash(payload) == "d8dcc0c05e36b2d5374df2c781413f26a10cc75b1c7ab9ff1ddf7ba9edc514f5")
        #expect(e.manifest.minimumBuild == 131 && e.qaOpeningReplay == true)
        #expect(entry.summary.count == 355 && entry.title == "Ohtani’s slump, by speed")
        guard case .trajectory(let story) = try StoryContract.decodeDocument(payload, entry: entry) else { Issue.record("Expected standard chart"); return }
        #expect(story.chart.kind == "bar" && story.chart.yAxis.minimum == 0 && story.chart.durationSeconds == 10)
        #expect(story.chart.series[0].points.map(\.y) == [36, 210])
        #expect(story.intro.contains(".036 (1-for-28)") && story.intro.contains(".210 (13-for-62)"))
        #expect(story.conclusion.contains(".280 at 95+ mph, .297 below 95"))
        #expect(FeaturedStoryPreview.additionalLibraryItems.map { $0.entry.id }.contains("pages-two-of-twenty-six"))
        #expect(PrivateStoryPreviews.items.count == 3 && ClevelandLaunchStory.item != nil && PrivateLaunchStory.item != nil)
    }
    @Test func privateLibraryRejectsDuplicateAndCorruptPayloads() throws {
        let e = try envelope()
        do { _ = try FeaturedStoryPreview.decodeLibrary(JSONEncoder().encode([e,e])); Issue.record("Accepted duplicate IDs") } catch {}
        var corrupt = e; corrupt = FeaturedStoryPreview.Envelope(manifest: e.manifest, payloadBase64: Data("{}".utf8).base64EncodedString(), qaOpeningReplay: true)
        do { _ = try FeaturedStoryPreview.decodeLibrary(JSONEncoder().encode([corrupt])); Issue.record("Accepted corrupt payload") } catch {}
    }
    @Test func datedArchivalSummaryPreservesReviewedCardUntilExpiry() throws {
        let e = try envelope(), entry = try #require(e.manifest.entry), payload = try #require(Data(base64Encoded: e.payloadBase64))
        let document = try StoryContract.decodeDocument(payload, entry: entry)
        let expiry = try #require(ISO8601DateFormatter().date(from: e.manifest.expiresAt))
        let item = FeaturedStoryItem(entry: entry, document: document, archivalHookSummary: e.archivalHookSummary, hookExpiresAt: expiry)
        #expect(item.hookSummary(at: expiry.addingTimeInterval(-1)) == entry.summary)
        #expect(item.hookSummary(at: expiry).contains("On October 14"))
        #expect(!item.hookSummary(at: expiry).contains("Tonight"))
    }
}
