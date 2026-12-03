import XCTest

@MainActor final class PadColors: XCTestCase {
    func testLastGameBasketballStats() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        continueAfterFailure = false
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NBA", "-lab.nba.team", "2"]
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let lastGame = app.buttons["lab.pad.latestGame"]
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let loaded = NSPredicate { _, _ in
                lastGame.exists && lastGame.label.contains("FT 1-2") && lastGame.label.contains("FG% 45")
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: nil)], timeout: 15), .completed)
            XCTAssertTrue(lastGame.label.contains("3P% 38"))
            XCTAssertNil(lastGame.label.range(of: #"(?:FG|3P)% [0-9]+\.[0-9]"#, options: .regularExpression))
            XCTAssertFalse(lastGame.label.contains("FT%"))
            for stat in ["TO 6", "STL 1", "BLK 0"] { XCTAssertTrue(lastGame.label.contains(stat)) }
            for stat in ["OREB 18", "DREB 28", "PF 30", "OREB 14", "DREB 32", "PF 13"] {
                XCTAssertTrue(lastGame.label.contains(stat), stat)
            }
            for player in ["Derrick White", "Paul George"] {
                XCTAssertTrue(lastGame.label.contains(player))
            }
            XCTAssertFalse(app.staticTexts["lab.pad.homeSchedule.header"].exists)
            let standings = app.descendants(matching: .any)["lab.pad.homeStandings"].firstMatch
            XCTAssertTrue(standings.segmentedControls["lab.pad.homeStandings.scope"].exists)
            XCTAssertFalse(standings.staticTexts["Standings"].exists)
            let next = app.descendants(matching: .any)["lab.pad.featuredGame"].firstMatch
            let date = next.staticTexts["lab.pad.featuredGame.date"]
            XCTAssertTrue(date.waitForExistence(timeout: 8))
            XCTAssertNotNil(date.label.range(of: #"^[A-Z][a-z]{2} [0-9]{1,2}$"#, options: .regularExpression))
            XCTAssertTrue(lastGame.label.hasPrefix("Nov 18 Lost vs Denver"), lastGame.label)
            let teams = next.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "nba.teamLink."))
            XCTAssertEqual(teams.count, 2)
            for team in teams.allElementsBoundByIndex {
                XCTAssertEqual(date.frame.midY, team.frame.midY, accuracy: 2)
            }
            let schedule = app.descendants(matching: .any)["lab.pad.homeSchedule"].firstMatch
            let panel = XCTAttachment(screenshot: schedule.screenshot())
            panel.name = orientation == .portrait ? "Games panel portrait" : "Games panel landscape"
            panel.lifetime = .keepAlways
            add(panel)
            let tiles = app.descendants(matching: .any)["lab.pad.recentResults"].firstMatch
            let results = XCTAttachment(screenshot: tiles.screenshot())
            results.name = orientation == .portrait ? "Recent results portrait" : "Recent results landscape"
            results.lifetime = .keepAlways
            add(results)
            let image = XCTAttachment(screenshot: lastGame.screenshot())
            image.name = orientation == .portrait ? "NBA Last Game portrait" : "NBA Last Game landscape"
            image.lifetime = .keepAlways
            add(image)
        }
    }

    func testLastGameWinWording() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NBA", "-lab.nba.team", "7"]
        app.launch()
        let result = app.buttons["lab.pad.latestGame"]
        let heading = NSPredicate(format: "label BEGINSWITH %@", "Nov 18 Won vs Boston")
        expectation(for: heading, evaluatedWith: result)
        waitForExpectations(timeout: 20)
    }

    func testHomePlayerRowsAndReadingSpace() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NFL", "-lab.nfl.team", "17",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let player = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "nfl.pad.homeLeaders.player.")).firstMatch
        let postRows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES %@", #"lab\.pad\.home\.posts\.[0-9]+"#))
        let postList = app.descendants(matching: .any)["lab.pad.home.posts"].firstMatch.scrollViews.firstMatch
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(player.waitForExistence(timeout: 20))
            XCTAssertEqual(player.frame.height, 28, accuracy: 1)
            XCTAssertTrue(postList.waitForExistence(timeout: 10))
            XCTAssertEqual(postList.frame.height, 276, accuracy: 1)
            let playerList = app.scrollViews["nfl.pad.homeLeaders.players"].firstMatch
            XCTAssertEqual(playerList.frame.height, 7 * player.frame.height, accuracy: 1)
            XCTAssertTrue(postRows.firstMatch.waitForExistence(timeout: 15))
            XCTAssertEqual(postRows.count, 5)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = orientation == .portrait ? "Compact Home portrait" : "Compact Home landscape"
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    func testStandingsOpensWithDivisionFirst() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NFL", "-lab.nfl.team", "17"]
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        app.buttons["nfl.pad.tab.standings"].tap()

        let scopes = app.segmentedControls["lab.pad.standings.scope"]
        let division = scopes.buttons["Division"]
        let conference = scopes.buttons["Conference"]
        XCTAssertTrue(division.waitForExistence(timeout: 8))
        XCTAssertLessThan(division.frame.midX, conference.frame.midX)
        XCTAssertTrue(division.isSelected)
        let group = app.staticTexts["AFC East"]
        XCTAssertTrue(group.waitForExistence(timeout: 20))
        conference.tap()
        XCTAssertTrue(conference.isSelected)
        XCTAssertFalse(group.exists)
        XCTAssertTrue(app.buttons["lab.pad.chooseTeam"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", " in AFC · ")).firstMatch.exists)
        app.buttons["nfl.pad.tab.today"].tap()
        app.buttons["nfl.pad.tab.standings"].tap()
        XCTAssertTrue(division.isSelected)
    }

    func testConferenceLeadersAndPlayInCutoffs() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES"]
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        app.buttons["lab.pad.sport.nfl"].tap()
        app.buttons["nfl.pad.tab.standings"].tap()
        let scope = app.segmentedControls["lab.pad.standings.scope"]
        let marked = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "nfl.pad.standing.", "Division leader"))
        for view in ["Division", "Conference"] {
            scope.buttons[view].tap()
            let eightLeaders = NSPredicate { _, _ in marked.count == 8 }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: eightLeaders, object: nil)], timeout: 15), .completed)
            let labels = marked.allElementsBoundByIndex.map(\.label)
            for name in ["Bills", "Steelers", "Jaguars", "Broncos", "Giants", "Bears", "Panthers", "49ers"] {
                XCTAssertTrue(labels.contains { $0.contains(name) }, name)
            }
        }

        app.buttons["lab.pad.sport.nba"].tap()
        app.buttons["nba.pad.tab.standings"].tap()
        let cutoffs = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "nba.pad.cutoff."))
        XCTAssertEqual(cutoffs.count, 0)
        scope.buttons["Conference"].tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "nba.pad.standing."))
        for (conference, rank, before, after) in [("East", 7, "Knicks", "Cavaliers"), ("West", 7, "Trail Blazers", "Nuggets"),
                                                  ("East", 11, "Pacers", "Wizards"), ("West", 11, "Warriors", "Suns")] {
            let header = app.staticTexts["nba.pad.cutoff.\(conference).\(rank)"]
            XCTAssertTrue(header.waitForExistence(timeout: 15))
            XCTAssertEqual(header.label, rank == 7 ? "PLAY-IN POSITIONS" : "OUTSIDE THE TOP 10")
            let above = rows.matching(NSPredicate(format: "label CONTAINS %@", before))
            let below = rows.matching(NSPredicate(format: "label CONTAINS %@", after))
            XCTAssertLessThanOrEqual(above.firstMatch.frame.maxY, header.frame.minY + 1)
            XCTAssertLessThanOrEqual(header.frame.maxY, below.firstMatch.frame.minY + 1)
        }
    }

    func testPortraitShowsEveryDivisionRow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        for (sport, teamCount) in [("nfl", 32), ("nhl", 32), ("nba", 30), ("mlb", 30)] {
            app.buttons["lab.pad.sport." + sport].tap()
            app.buttons[sport + ".pad.tab.standings"].tap()
            let team = app.buttons["lab.pad.chooseTeam"]
            let scopes = app.segmentedControls["lab.pad.standings.scope"]
            XCTAssertTrue(scopes.buttons["Division"].isSelected)
            XCTAssertGreaterThan(scopes.frame.minX, team.frame.maxX)
            XCTAssertEqual(scopes.frame.midY, team.frame.midY, accuracy: 3)
            let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", sport + ".pad.standing."))
            let loaded = NSPredicate { _, _ in rows.count == teamCount }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: nil)], timeout: 20), .completed, sport)
            let viewport = app.scrollViews["lab.pad.content"].firstMatch.frame.intersection(app.frame)
            let bottom = rows.allElementsBoundByIndex.map(\.frame.maxY).max() ?? .infinity
            XCTAssertLessThanOrEqual(bottom, viewport.maxY, sport)
        }
    }

    func testCompactNewsDescriptionsAndPublicationTimes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NBA", "-lab.nba.team", "2",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchEnvironment["NBA_UI_OFFLINE"] = "1"
        let published = Date.now.addingTimeInterval(-3600)
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        day.timeZone = .gmt
        let localURL = "https://www.bostonglobe.com/sports/celtics/preview-test"
        app.launchEnvironment["LAB_UI_PRESS_FIXTURE"] = """
        <rss><channel><item><title>Celtics practice update</title><link>\(localURL)</link>
        <description>A look at the afternoon practice.</description><pubDate>\(day.string(from: published))</pubDate></item></channel></rss>
        """
        app.launchEnvironment["LAB_UI_NEWS_FIXTURE"] = """
        {"articles":[{"id":"news-layout-test","headline":"A look at the Celtics","description":"Boston prepares for the next game.","published":"\(ISO8601DateFormatter().string(from: published))","categories":[{"teamId":2}],"links":{"web":{"href":"https://www.espn.com/story/preview-test"}}}]}
        """
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        app.buttons["nba.pad.tab.news"].tap()
        let local = app.buttons["lab.pad.news.article." + localURL]
        let national = app.buttons["lab.pad.news.article.news-layout-test"]
        var dayStyle = Date.FormatStyle.dateTime.month(.abbreviated).day()
        dayStyle.timeZone = .gmt
        let localDay = published.formatted(dayStyle)
        let exactDate = published.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(local.waitForExistence(timeout: 15))
            XCTAssertTrue(national.waitForExistence(timeout: 15))
            XCTAssertTrue(local.label.contains("A look at the afternoon practice."), local.label)
            XCTAssertTrue(local.label.hasSuffix(localDay), local.label)
            XCTAssertTrue(national.label.contains("Boston prepares for the next game."), national.label)
            XCTAssertTrue(national.label.contains(exactDate), national.label)
            XCTAssertEqual(local.frame.height, national.frame.height, accuracy: 2)
            XCTAssertLessThan(local.frame.height, 90)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "News columns \(orientation == .portrait ? "portrait" : "landscape")"
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    func testNewsColumnsScrollIndependently() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NBA", "-lab.nba.team", "2",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchEnvironment["NBA_UI_OFFLINE"] = "1"
        let formatter = ISO8601DateFormatter()
        let now = Date.now
        let rss = (1...40).map { index in
            "<item><title>Local practice report \(index)</title><link>https://www.bostonglobe.com/sports/celtics/scroll-\(index)</link><description>Updates from Boston practice.</description><pubDate>\(formatter.string(from: now.addingTimeInterval(Double(-index * 60))))</pubDate></item>"
        }.joined()
        app.launchEnvironment["LAB_UI_PRESS_FIXTURE"] = "<rss><channel>\(rss)</channel></rss>"
        let articles: [[String: Any]] = (1...40).map { index in
            ["id": "scroll-\(index)", "headline": "League practice report \(index)", "description": "Updates from around the league.",
             "published": formatter.string(from: now.addingTimeInterval(Double(-index * 60))), "categories": [["teamId": 2]],
             "links": ["web": ["href": "https://www.espn.com/story/scroll-\(index)"]]]
        }
        app.launchEnvironment["LAB_UI_NEWS_FIXTURE"] = String(decoding: try JSONSerialization.data(withJSONObject: ["articles": articles]), as: UTF8.self)
        continueAfterFailure = false
        defer { XCUIDevice.shared.orientation = .portrait }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            app.launch()
            app.buttons["nba.pad.tab.news"].tap()
            let local = app.scrollViews["lab.pad.news.scroll.local"]
            let league = app.scrollViews["lab.pad.news.scroll.league"]
            let firstLocal = local.buttons["lab.pad.news.article.https://www.bostonglobe.com/sports/celtics/scroll-1"]
            let firstLeague = league.buttons["lab.pad.news.article.scroll-1"]
            XCTAssertTrue(firstLocal.waitForExistence(timeout: 15))
            XCTAssertTrue(firstLeague.isHittable)
            XCTAssertFalse(app.staticTexts["The Celtics briefing"].exists)
            XCTAssertTrue(app.staticTexts["lab.pad.news.sources"].label.contains("Globe"))
            let leagueY = firstLeague.frame.minY
            local.swipeUp()
            XCTAssertFalse(firstLocal.isHittable)
            XCTAssertEqual(firstLeague.frame.minY, leagueY, accuracy: 1)
            let visible = try XCTUnwrap(local.buttons.allElementsBoundByIndex.first { $0.isHittable })
            let anchor = local.buttons[visible.identifier]
            let anchorY = anchor.frame.minY
            league.swipeUp()
            XCTAssertFalse(firstLeague.isHittable)
            XCTAssertEqual(anchor.frame.minY, anchorY, accuracy: 1)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Independent News columns \(orientation == .portrait ? "portrait" : "landscape")"
            shot.lifetime = .keepAlways
            add(shot)
            app.terminate()
        }
    }

    func testXColumnsScrollIndependently() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NFL", "-lab.nfl.team", "17",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        let formatter = ISO8601DateFormatter()
        let now = Date.now
        let posts: [[String: Any]] = (1...45).map { index in
            ["id": String(index), "text": "A short practice update for New England.", "url": "https://x.com/sample/status/\(index)",
             "published": formatter.string(from: now.addingTimeInterval(Double(-index * 60))), "likes": index,
             "author": "Practice report", "handle": "sample"]
        }
        let fixture: [String: Any] = ["sport": "nfl", "team_id": "17", "source_kind": "syndication-lab",
                                      "source_url": "https://x.com/i/lists/1574085879840342016",
                                      "generated_at": formatter.string(from: now), "likes_as_of": formatter.string(from: now),
                                      "recent": posts, "popular": posts]
        app.launchEnvironment["NBA_UI_SOCIAL_FIXTURE"] = String(decoding: try JSONSerialization.data(withJSONObject: fixture), as: UTF8.self)
        continueAfterFailure = false
        defer { XCUIDevice.shared.orientation = .portrait }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            app.launch()
            app.buttons["nfl.pad.tab.social"].tap()
            let recent = app.scrollViews["lab.pad.social.scroll.recent"]
            let popular = app.scrollViews["lab.pad.social.scroll.popular"]
            let firstRecent = recent.descendants(matching: .any)["lab.pad.social.post.1"].firstMatch
            let firstPopular = popular.descendants(matching: .any)["lab.pad.social.post.45"].firstMatch
            XCTAssertTrue(firstRecent.waitForExistence(timeout: 15))
            XCTAssertTrue(firstPopular.isHittable)
            XCTAssertLessThan(recent.frame.maxX, popular.frame.minX)
            XCTAssertEqual(recent.frame.minY, popular.frame.minY, accuracy: 1)
            XCTAssertLessThanOrEqual(firstRecent.frame.height, 65)
            let popularY = firstPopular.frame.minY
            recent.swipeUp()
            XCTAssertFalse(firstRecent.isHittable)
            XCTAssertEqual(firstPopular.frame.minY, popularY, accuracy: 1)
            let visible = try XCTUnwrap(recent.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "lab.pad.social.post."))
                .allElementsBoundByIndex.first { $0.isHittable })
            let anchor = recent.descendants(matching: .any)[visible.identifier].firstMatch
            let anchorY = anchor.frame.minY
            popular.swipeUp()
            XCTAssertFalse(firstPopular.isHittable)
            XCTAssertEqual(anchor.frame.minY, anchorY, accuracy: 1)
            app.terminate()
        }
    }

    func testStatsWorkspaceAndTeamDropdowns() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NBA"]
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()

        let picker = app.buttons["lab.pad.chooseTeam"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15))
        if picker.value as? String != "Boston Celtics" {
            picker.tap()
            app.buttons["nba.team.2"].tap()
        }
        let stats = app.buttons["nba.pad.tab.stats"]
        XCTAssertTrue(stats.waitForExistence(timeout: 15))
        stats.tap()
        let pool = app.buttons["lab.pad.stats.pool"]
        let points = app.buttons["nba.pad.leaders.column.pointsPerGame"]
        let games = app.buttons["nba.pad.leaders.column.gamesPlayed"]
        let fouls = app.buttons["nba.pad.leaders.column.avgFouls"]
        let minutes = app.buttons["nba.pad.leaders.column.avgMinutes"]
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(points.waitForExistence(timeout: 25))
            XCTAssertTrue(games.isHittable)
            XCTAssertTrue(minutes.isHittable)
            XCTAssertTrue(fouls.isHittable)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = orientation == .portrait ? "NBA stats portrait" : "NBA stats landscape"
            shot.lifetime = .keepAlways
            add(shot)
        }
        games.tap()
        XCTAssertEqual(games.value as? String, "Descending")
        let firstGames = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                                                              "nba.pad.leaders.cell.", ".gamesPlayed")).firstMatch
        XCTAssertTrue(firstGames.exists)
        XCTAssertFalse(firstGames.label.contains("—"))
        for name in ["Eastern Conference", "Entire NBA", "Current roster", "Team leaders"] {
            pool.tap()
            app.buttons[name].tap()
            XCTAssertTrue(pool.label.contains(name))
            if name == "Current roster" {
                XCTAssertTrue(app.buttons["nba.pad.leaders.column.jersey"].waitForExistence(timeout: 15))
            }
        }
        XCUIDevice.shared.orientation = .portrait
        for (index, page) in ["stats", "standings", "games", "news", "social", "today"].enumerated() {
            let tab = app.buttons["nba.pad.tab.\(page)"]
            tab.tap()
            XCTAssertTrue(picker.waitForExistence(timeout: 8))
            picker.tap()
            let choice = app.buttons[index.isMultiple(of: 2) ? "nba.team.1" : "nba.team.2"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
            let expected = index.isMultiple(of: 2) ? "Atlanta Hawks" : "Boston Celtics"
            let updated = NSPredicate(format: "value == %@", expected)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: updated, object: picker)], timeout: 8), .completed)
            XCTAssertTrue(tab.isSelected)
        }
    }

    func testHome() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let origin = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.nfl.team", "17", "-lab.nba.team", "2"]
        app.launchEnvironment["HUB_API_ROOT"] = origin
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }

        let sidebar = app.descendants(matching: .any)["lab.pad.sidebar"]
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.46))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.46))
        func checkPortraitNavigation() {
            XCTAssertTrue(app.buttons["lab.pad.refresh"].waitForExistence(timeout: 8))
            XCTAssertFalse(sidebar.exists)
            XCTAssertFalse(app.buttons["Show Sidebar"].exists)
            start.press(forDuration: 0.1, thenDragTo: end)
            XCTAssertFalse(sidebar.exists)
        }

        let football = app.buttons["lab.pad.sport.nfl"]
        XCTAssertTrue(football.waitForExistence(timeout: 15))
        football.tap()
        XCTAssertTrue(football.isSelected)
        checkPortraitNavigation()
        let standings = app.segmentedControls["lab.pad.homeStandings.scope"]
        XCTAssertTrue(standings.waitForExistence(timeout: 20))
        standings.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["nfl.pad.homeStanding.division.17"].waitForExistence(timeout: 15))
        let post = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "lab.pad.home.posts.")).matching(NSPredicate(format: "identifier != %@ AND identifier != %@ AND identifier != %@","lab.pad.home.posts.header","lab.pad.home.posts.mode","lab.pad.home.posts.error"))
        XCTAssertTrue(post.firstMatch.waitForExistence(timeout: 15))
        capture("Patriots")
        standings.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["nfl.pad.homeStanding.conference.17"].isSelected)
        let leaders = app.segmentedControls["lab.pad.home.leaders.group"]
        leaders.buttons["Defense"].tap()
        XCTAssertTrue(leaders.buttons["Defense"].isSelected)
        let headlines = app.segmentedControls["lab.pad.home.headlines.mode"]
        headlines.buttons["National"].tap()
        XCTAssertTrue(headlines.buttons["National"].isSelected)
        let posts = app.segmentedControls["lab.pad.home.posts.mode"]
        posts.buttons["Most Liked"].tap()
        XCTAssertTrue(posts.buttons["Most Liked"].isSelected)
        posts.buttons["Recent"].tap()
        headlines.buttons["Local"].tap()
        standings.buttons.element(boundBy: 0).tap()
        app.buttons["lab.pad.sport.nba"].tap()
        XCTAssertTrue(app.buttons["nba.pad.homeStanding.division.2"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["lab.pad.sport.nba"].isSelected)
        capture("Celtics")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["nba.pad.tab.today"].waitForExistence(timeout: 10))
        XCTAssertTrue(sidebar.waitForExistence(timeout: 8))
        capture("Celtics-landscape")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(sidebar.waitForNonExistence(timeout: 8))
        checkPortraitNavigation()
        app.buttons["nba.pad.tab.standings"].tap()
        XCTAssertTrue(app.buttons["nba.pad.tab.standings"].isSelected)
        XCTAssertFalse(sidebar.exists)
        app.buttons["nba.pad.tab.today"].tap()
    }
}
