import XCTest

@MainActor final class PhoneNewsPreview: XCTestCase {
    func testSingleColumnNews() throws { try checkNews(large: false) }
    func testSingleColumnNewsAtLargestText() throws { try checkNews(large: true) }

    private func checkNews(large: Bool) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall.ColorPreview")
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NBA", "-lab.nba.team", "2",
                               "-UIPreferredContentSizeCategoryName", large ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryL"]
        app.launchEnvironment["HUB_API_ROOT"] = "http://127.0.0.1:8765"
        app.launchEnvironment["NBA_UI_OFFLINE"] = "1"
        let published = Date.now.addingTimeInterval(-3600)
        let timestamp = ISO8601DateFormatter().string(from: published)
        app.launchEnvironment["LAB_UI_PRESS_FIXTURE"] = """
        <rss><channel><item><title>Celtics practice update</title><link>https://www.bostonglobe.com/sports/celtics/preview-test</link><description>Boston prepares for its next game with an afternoon practice focused on defense and ball movement.</description><pubDate>\(timestamp)</pubDate></item></channel></rss>
        """
        app.launchEnvironment["LAB_UI_NEWS_FIXTURE"] = """
        {"articles":[{"id":"preview-national","headline":"A closer look at Boston’s season","description":"A look at the players and matchups shaping Boston’s next stretch of games.","published":"\(timestamp)","categories":[{"teamId":2}],"links":{"web":{"href":"https://www.espn.com/story/preview-national"}}}]}
        """
        app.launch()
        if large {
            app.buttons["nba.pageMenu"].tap()
            app.buttons["nba.page.news"].tap()
        } else { app.buttons["nba.tab.news"].tap() }
        let selector = app.segmentedControls["lab.news.coverage"]
        XCTAssertTrue(selector.waitForExistence(timeout: 10))
        if !large {
            let team = app.buttons["nba.news.chooseTeam"]
            XCTAssertEqual(team.frame.midY, selector.frame.midY, accuracy: 8)
            XCTAssertGreaterThan(selector.frame.minX, team.frame.maxX - 2)
        }
        XCTAssertTrue(app.staticTexts["lab.news.localSources"].label.contains("Globe"))
        let local = app.buttons["lab.news.article.local"].firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 15))
        XCTAssertTrue(local.label.contains("afternoon practice"))
        XCTAssertTrue(local.label.contains(published.formatted(.dateTime.month(.abbreviated).day().hour().minute())))
        XCTAssertGreaterThan(local.frame.width, app.frame.width * 0.8)
        XCTAssertFalse(app.buttons["lab.news.article.general"].exists)
        capture(large ? "Local large text" : "Local single column")
        selector.buttons["National"].tap()
        let national = app.buttons["lab.news.article.general"].firstMatch
        XCTAssertTrue(national.waitForExistence(timeout: 10))
        XCTAssertTrue(national.label.contains("players and matchups"))
        XCTAssertFalse(local.exists)
        capture(large ? "National large text" : "National single column")
        selector.buttons["Local"].tap()
        XCTAssertTrue(local.waitForExistence(timeout: 10))
    }
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
}
