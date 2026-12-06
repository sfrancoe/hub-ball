import Foundation
import Testing
@testable import Hub_Ball

@Suite("Bluesky public social provider")
struct BlueskySocialTests {
    @Test func constructsCanonicalWebPermalinkFromAtURI() {
        let url = BlueskySocialProvider.postWebURL(
            handle: "celticsbeat.bsky.social",
            atURI: "at://did:plc:abc123/app.bsky.feed.post/3lbxyz789"
        )
        #expect(url?.absoluteString == "https://bsky.app/profile/celticsbeat.bsky.social/post/3lbxyz789")
        #expect(BlueskySocialProvider.postWebURL(handle: "", atURI: "at://did:plc:abc/app.bsky.feed.post/1") == nil)
        #expect(BlueskySocialProvider.postWebURL(handle: "user.bsky.social", atURI: "https://invalid") == nil)
    }

    @Test func feedDiscoveryRejectsCrossSportCollisions() throws {
        let celtics = try #require(LabSport.nba.team("2"))
        let celticsPayload = """
        {
          "feeds": [
            {"uri": "at://did:plc:1/app.bsky.feed.generator/scottish", "displayName": "Celtic FC Glasgow", "description": "SPFL Scottish Premiership updates", "likeCount": 500},
            {"uri": "at://did:plc:2/app.bsky.feed.generator/boston", "displayName": "Boston Celtics NBA", "description": "Celtics basketball news and game threads", "likeCount": 12}
          ]
        }
        """
        let chosenCeltics = try BlueskySocialProvider.selectBestFeedURI(from: Data(celticsPayload.utf8), for: celtics)
        #expect(chosenCeltics == "at://did:plc:2/app.bsky.feed.generator/boston")

        let athletics = try #require(LabSport.mlb.teams.first { $0.name == "Athletics" })
        let athleticsPayload = """
        {
          "feeds": [
            {"uri": "at://did:plc:3/app.bsky.feed.generator/college", "displayName": "Huskers Athletics", "description": "University athletics and NCAA sports", "likeCount": 80},
            {"uri": "at://did:plc:4/app.bsky.feed.generator/mlb-as", "displayName": "Athletics Baseball", "description": "MLB Oakland and Sacramento Athletics baseball", "likeCount": 5}
          ]
        }
        """
        let chosenAthletics = try BlueskySocialProvider.selectBestFeedURI(from: Data(athleticsPayload.utf8), for: athletics)
        #expect(chosenAthletics == "at://did:plc:4/app.bsky.feed.generator/mlb-as")
    }

    @Test func parsesBlueskyFeedWithQuotesMediaSpamFilterAnd24HourRanking() throws {
        let celtics = try #require(LabSport.nba.team("2"))
        let now = ISO8601DateFormatter().date(from: "2026-12-06T18:00:00Z")!
        let payload = """
        {
          "feed": [
            {
              "post": {
                "uri": "at://did:plc:a/app.bsky.feed.post/post1",
                "cid": "cid-1",
                "author": {"handle": "beatwriter.bsky.social", "displayName": "Boston Beat", "avatar": "https://cdn.bsky.app/img/avatar/1.jpg"},
                "record": {"text": "Jayson Tatum drops 27 points as Celtics beat Detroit 117-103.", "createdAt": "2026-12-06T17:30:00Z"},
                "embed": {
                  "images": [{"thumb": "https://cdn.bsky.app/img/thumb/1.jpg"}],
                  "record": {"author": {"handle": "celticsstats.bsky.social", "displayName": "Celtics Stats"}, "value": {"text": "Third straight win for Boston."}}
                },
                "likeCount": 42
              }
            },
            {
              "post": {
                "uri": "at://did:plc:b/app.bsky.feed.post/post2",
                "cid": "cid-2",
                "author": {"handle": "hoopsfan.bsky.social", "displayName": "Hoops Fan"},
                "record": {"text": "Payton Pritchard shooting lights out off the bench again tonight!", "createdAt": "2026-12-06T16:00:00Z"},
                "likeCount": 120
              }
            },
            {
              "post": {
                "uri": "at://did:plc:c/app.bsky.feed.post/spam1",
                "cid": "cid-spam",
                "author": {"handle": "stickers.bsky.social", "displayName": "Stickers"},
                "record": {"text": "#CelticStickers", "createdAt": "2026-12-06T17:45:00Z"},
                "likeCount": 999
              }
            },
            {
              "post": {
                "uri": "at://did:plc:e/app.bsky.feed.post/promo1",
                "cid": "cid-promo",
                "author": {"handle": "feedcreator.bsky.social", "displayName": "Bluesky Feed Creator"},
                "record": {"text": "This feed was created using the free version of Bluesky Feed Creator.", "createdAt": "2026-12-06T17:55:00Z"},
                "likeCount": 400
              }
            },
            {
              "post": {
                "uri": "at://did:plc:f/app.bsky.feed.post/offtopic1",
                "cid": "cid-offtopic",
                "author": {"handle": "writer.bsky.social", "displayName": "Random Writer"},
                "record": {"text": "Andor was incredible, one of the best Star Wars shows ever made.", "createdAt": "2026-12-06T17:50:00Z"},
                "likeCount": 250
              }
            },
            {
              "post": {
                "uri": "at://did:plc:d/app.bsky.feed.post/old1",
                "cid": "cid-old",
                "author": {"handle": "archive.bsky.social", "displayName": "Old Post"},
                "record": {"text": "Throwback to last week's Celtics blowout victory over Washington.", "createdAt": "2026-12-04T12:00:00Z"},
                "likeCount": 500
              }
            }
          ]
        }
        """

        let feed = try BlueskySocialProvider.parseFeed(
            Data(payload.utf8),
            team: celtics,
            feedURI: "at://did:plc:test/app.bsky.feed.generator/celtics",
            now: now
        )
        #expect(feed.sourceKind == BlueskySocialProvider.sourceKind)
        #expect(NBASocialFeed.permits(feed.sourceKind, labBuild: false))
        #expect(feed.permitted)

        // Spam filtered out; 3 legitimate posts remain newest-first
        let recent = NBASocial.select(
            feed.recent.compactMap { post in
                guard let date = post.date else { return nil }
                return NBASocialPost(
                    id: post.id, teamID: feed.teamID, text: post.text, author: post.author,
                    url: post.url, published: date, likes: post.likes, handle: post.handle,
                    quotedText: post.quotedText, quotedAuthor: post.quotedAuthor,
                    quotedHandle: post.quotedHandle, avatar: post.avatar, media: post.media
                )
            },
            team: celtics.id,
            mode: .recent,
            now: now
        )
        #expect(recent.map(\.id) == ["cid-1", "cid-2", "cid-old"])
        #expect(recent.first?.url.host == "bsky.app")
        #expect(recent.first?.media == "https://cdn.bsky.app/img/thumb/1.jpg")
        #expect(recent.first?.quotedText == "Third straight win for Boston.")

        // Most Liked excludes posts older than 24h ("cid-old") and ranks by likes desc
        let popular = NBASocial.select(recent, team: celtics.id, mode: .popular, now: now)
        #expect(popular.map(\.id) == ["cid-2", "cid-1"])
    }

    @Test func filtersCommonEnglishWordNoiseForTeamsLikeBills() throws {
        let bills = try #require(LabSport.nfl.teams.first { $0.name == "Bills" })
        let now = ISO8601DateFormatter().date(from: "2026-12-06T18:00:00Z")!
        let payload = """
        {
          "feed": [
            {
              "post": {
                "uri": "at://did:plc:1/app.bsky.feed.post/congress",
                "cid": "cid-congress",
                "author": {"handle": "pol.bsky.social", "displayName": "Politics"},
                "record": {"text": "Over four decades in Congress, he sponsored several major bills in the Senate.", "createdAt": "2026-12-06T17:55:00Z"},
                "likeCount": 12
              }
            },
            {
              "post": {
                "uri": "at://did:plc:2/app.bsky.feed.post/car",
                "cid": "cid-car",
                "author": {"handle": "budget.bsky.social", "displayName": "Budget"},
                "record": {"text": "Employed full time again! Take that bills and car payments!", "createdAt": "2026-12-06T17:50:00Z"},
                "likeCount": 4
              }
            },
            {
              "post": {
                "uri": "at://did:plc:3/app.bsky.feed.post/nfl",
                "cid": "cid-nfl",
                "author": {"handle": "buffalobeat.bsky.social", "displayName": "Buffalo Beat"},
                "record": {"text": "Josh Allen and the Buffalo Bills kick off in Foxborough at 4:25 PM. Go Bills!", "createdAt": "2026-12-06T17:45:00Z"},
                "likeCount": 88
              }
            }
          ]
        }
        """
        let feed = try BlueskySocialProvider.parseFeed(
            Data(payload.utf8),
            team: bills,
            feedURI: "at://did:plc:test/app.bsky.feed.generator/bills",
            now: now
        )
        #expect(feed.recent.map(\.id) == ["cid-nfl"])
    }
}
