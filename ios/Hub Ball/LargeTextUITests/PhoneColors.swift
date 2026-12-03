import XCTest

@MainActor final class PhoneColors: XCTestCase {
    func testFantasyTabPlacementAndScoring() throws {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.nfl.team", "17",
                               "-lab.stats.group.nfl", "fantasy", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let sportPrefix = pad ? "lab.pad.sport." : "lab.sport."
        app.buttons[sportPrefix + "nfl"].tap()
        let prefix = pad ? "nfl.pad.tab." : "nfl.tab."
        let stats = app.buttons[prefix + "stats"]
        let fantasy = app.buttons[prefix + "fantasy"]
        let news = app.buttons[prefix + "news"]
        XCTAssertTrue(fantasy.waitForExistence(timeout: 8))
        if pad {
            XCTAssertLessThan(stats.frame.midX, fantasy.frame.midX)
            XCTAssertLessThan(fantasy.frame.midX, news.frame.midX)
        } else {
            XCTAssertEqual(stats.frame.midY, fantasy.frame.midY, accuracy: 2)
            XCTAssertGreaterThan(fantasy.frame.minX, stats.frame.midX)
        }
        stats.tap()
        XCTAssertFalse(app.segmentedControls["nfl.fantasy.scoring"].exists)
        fantasy.tap()
        let scoring = app.segmentedControls["nfl.fantasy.scoring"]
        XCTAssertTrue(scoring.waitForExistence(timeout: 8))
        if pad {
            app.buttons["nfl.fantasy.scope.2"].tap()
        } else {
            app.buttons["nfl.fantasy.scope.2"].tap()
        }
        scoring.buttons["Half PPR"].tap()
        let player = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "nfl.fantasy.player.")).firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 20))
        XCTAssertTrue(scoring.buttons["Half PPR"].isSelected)
        if pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(fantasy.waitForExistence(timeout: 8))
            XCTAssertTrue(fantasy.isSelected)
        }
        news.tap()
        XCTAssertTrue(news.isSelected)
        app.buttons[sportPrefix + "nba"].tap()
        XCTAssertFalse(app.buttons[pad ? "nba.pad.tab.fantasy" : "nba.tab.fantasy"].exists)
    }

    func testPadFantasySpacingAndPrecision() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NFL",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let fantasyTab = app.buttons["nfl.pad.tab.fantasy"]
        let menu = app.buttons["lab.pad.sectionMenu"]
        XCTAssertTrue(fantasyTab.waitForExistence(timeout: 5) || menu.waitForExistence(timeout: 5))
        if fantasyTab.exists { fantasyTab.tap() }
        else { menu.tap(); app.buttons["Fantasy"].tap() }
        app.buttons["lab.pad.chooseTeam"].tap()
        let patriots = app.buttons["New England Patriots"]
        XCTAssertTrue(patriots.waitForExistence(timeout: 5))
        patriots.tap()
        let total = app.buttons["nfl.fantasy.column.total"]
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let team = app.buttons["nfl.fantasy.scope.0"]
            let conference = app.buttons["nfl.fantasy.scope.1"]
            let league = app.buttons["nfl.fantasy.scope.2"]
            XCTAssertEqual(team.frame.midY, conference.frame.midY, accuracy: 2)
            XCTAssertEqual(team.frame.midY, league.frame.midY, accuracy: 2)
            for scope in [conference, league, team] {
                scope.tap()
                XCTAssertTrue(scope.isSelected)
                XCTAssertFalse(app.scrollViews["lab.pad.teamMenu"].exists)
            }
            let scoring = app.segmentedControls["nfl.fantasy.scoring"]
            for position in ["Players", "QB", "RB", "WR", "TE", "K", "DST"] {
                let tile = app.buttons["nfl.fantasy.position." + position]
                XCTAssertTrue(tile.isHittable)
                XCTAssertGreaterThan(tile.frame.minY, scoring.frame.maxY)
                tile.tap()
                XCTAssertTrue(tile.isSelected)
            }
            app.buttons["nfl.fantasy.position.Players"].tap()
            let average = app.buttons["nfl.fantasy.column.average"]
            let week = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "nfl.fantasy.column.[0-9]+" )).firstMatch
            XCTAssertTrue(week.waitForExistence(timeout: 8))
            XCTAssertGreaterThanOrEqual(total.frame.width, 64)
            XCTAssertEqual(total.frame.width, average.frame.width, accuracy: 1)
            XCTAssertEqual(average.frame.width, week.frame.width, accuracy: 1)
            XCTAssertEqual(average.frame.midX - total.frame.midX, total.frame.width, accuracy: 1)
            XCTAssertEqual(week.frame.midX - average.frame.midX, total.frame.width, accuracy: 1)
            let cells = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "nfl.fantasy.cell."))
            XCTAssertGreaterThan(cells.count, 0)
            for cell in cells.allElementsBoundByIndex.prefix(30) {
                let value = cell.label.components(separatedBy: ", ").last ?? ""
                if value == "—" || value == "BYE" { continue }
                XCTAssertNotNil(value.range(of: #"^~?-?[0-9,]+\.[0-9]$"#, options: .regularExpression), cell.label)
            }
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Fantasy \(orientation == .portrait ? "portrait" : "landscape")"
            shot.lifetime = .keepAlways
            add(shot)
        }
        app.buttons["lab.pad.chooseTeam"].tap()
        let bills = app.buttons["Buffalo Bills"]
        XCTAssertTrue(bills.waitForExistence(timeout: 5))
        bills.tap()
        let changed = app.buttons["nfl.fantasy.scope.0"]
        let changedTeam = NSPredicate(format: "label == %@", "Buffalo Bills")
        expectation(for: changedTeam, evaluatedWith: changed)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(changed.isSelected)
        XCTAssertFalse(app.scrollViews["lab.pad.teamMenu"].exists)
    }

    func testNFLSectionsFitOneRow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        app.launchEnvironment["NBA_UI_OFFLINE"] = "1"
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NFL",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let home = app.buttons["nfl.tab.today"]
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        for section in ["today", "standings", "stats", "fantasy", "news", "social", "games"] {
            let tab = app.buttons["nfl.tab." + section]
            XCTAssertTrue(tab.isHittable)
            XCTAssertEqual(tab.frame.midY, home.frame.midY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(tab.frame.minX, 0)
            XCTAssertLessThanOrEqual(tab.frame.maxX, app.frame.width)
            tab.tap()
            XCTAssertTrue(tab.isSelected)
        }
        app.buttons["nfl.tab.fantasy"].tap()
        let scoring = app.segmentedControls["nfl.fantasy.scoring"]
        XCTAssertTrue(scoring.exists)
        let all = app.buttons["nfl.fantasy.position.Players"]
        for position in ["Players", "QB", "RB", "WR", "TE", "K", "DST"] {
            let tile = app.buttons["nfl.fantasy.position." + position]
            XCTAssertTrue(tile.isHittable)
            XCTAssertEqual(tile.frame.midY, all.frame.midY, accuracy: 1)
            XCTAssertGreaterThan(tile.frame.minY, scoring.frame.maxY)
            tile.tap()
            XCTAssertTrue(tile.isSelected)
        }
        all.tap()
        XCTAssertFalse(app.buttons["nfl.fantasy.position"].exists)
        XCTAssertFalse(app.buttons["nfl.fantasy.sort"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Regular season ·")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Single row NFL navigation"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testNavigation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let origin = try XCTUnwrap(ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"])
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchEnvironment["HUB_API_ROOT"] = origin
        app.launch()
        for (league, name) in [("nfl", "Patriots"), ("nba", "Celtics")] {
            app.buttons["lab.sport." + league].tap()
            let standings = app.buttons[league + ".homeStandings"]
            XCTAssertTrue(standings.waitForExistence(timeout: 20))
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            add(screenshot)
            standings.tap()
            XCTAssertTrue(app.buttons[league + ".tab.standings"].isSelected)
            app.buttons[league + ".tab.today"].tap()
            XCTAssertTrue(app.buttons[league + ".tab.today"].isSelected)
        }
    }
}
