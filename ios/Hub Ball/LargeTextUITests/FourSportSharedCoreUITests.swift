import XCTest

@MainActor final class FourSportSharedCoreUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.orientation = .portrait
    }
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }
    private func makeApp(teams: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        let origin = ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"] ?? ""
        let url = URL(string: origin)
        precondition(url?.scheme == "http" && ["127.0.0.1", "localhost"].contains(url?.host ?? ""),
                     "Original-app shared UI tests require an explicit loopback fixture")
        app.launchEnvironment = ["HUB_FOUR_SPORT_UI_TESTS": "1", "NBA_UI_ISOLATED_CACHE": "1",
            "HUB_API_ROOT": origin, "HUB_DATA_ROOT": origin + "/data"]
        app.launchArguments = ["-reset-four-sport-onboarding", "-hubSelectedTeam", "boston",
            "-hubCompletedTeamOnboarding", "YES",
            "-lab.nba.team", teams["nba"] ?? "2", "-lab.nfl.team", teams["nfl"] ?? "17",
            "-lab.mlb.team", teams["mlb"] ?? "2", "-lab.nhl.team", teams["nhl"] ?? "1"]
        return app
    }
    private func selectCurrentStatistics(_ sport: String, in app: XCUIApplication) {
        let title = sport == "mlb" ? "Batting" : sport == "nhl" ? "Skaters" : "Offense"
        let button = app.segmentedControls["\(sport).leaders.side"].buttons[title]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        reveal(button, in: app, sport: sport)
        XCTAssertTrue(button.isHittable); button.tap()
    }
    private func launch(_ app: XCUIApplication) {
        app.launch()
        if ProcessInfo.processInfo.environment["HUB_SHARED_LANDSCAPE_UI"] == "1" {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 10), .completed, "App did not reach landscape bounds")
        }
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, sport: String) {
        let scroll = app.scrollViews["\(sport).pageScroll"]
        for _ in 0..<20 where !element.isHittable {
            let above = element.frame.midY < scroll.frame.midY
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: above ? 0.35 : 0.7))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: above ? 0.65 : 0.4))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }
    func testIPadViewSizeScalesThePhoneLayout() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        continueAfterFailure = false
        let app = makeApp()
        app.launchArguments += ["-lab.nfl.pageOrder", "today,standings,stats,news,social,games,players"]
        app.launch()

        let sport = app.buttons["lab.sport.nfl"]
        let menu = app.buttons["lab.pad.phoneSize"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        sport.tap()
        let standings = app.buttons["nfl.tab.standings"]
        XCTAssertTrue(standings.waitForExistence(timeout: 10))
        standings.tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "nfl.standing.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "NFL standings fixture did not load")

        var widths: [CGFloat] = []
        for size in ["standard", "larger", "largest"] {
            XCTAssertTrue(menu.isHittable)
            menu.tap()
            let choice = app.buttons["lab.pad.phoneSize.\(size)"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            if size == "largest" {
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "hub-ball-ipad-view-size-menu"
                shot.lifetime = .keepAlways
                add(shot)
            }
            choice.tap()
            XCTAssertEqual(menu.value as? String, size.capitalized)
            XCTAssertTrue(standings.isSelected)
            XCTAssertTrue(row.exists)
            widths.append(sport.frame.width)
        }
        XCTAssertGreaterThan(widths[1], widths[0] * 1.2)
        XCTAssertGreaterThan(widths[2], widths[1] * 1.15)

        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 10), .completed)
        XCTAssertTrue(standings.isSelected)
        XCTAssertEqual(menu.value as? String, "Largest")
        XCTAssertTrue(app.buttons["nfl.settings"].isHittable)

        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        app.launch()
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        XCTAssertEqual(menu.value as? String, "Largest")
    }

    func testIPhoneUsesItsFullWidthWithoutViewSize() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = makeApp()
        app.launch()
        let firstSport = app.buttons["lab.sport.mlb"]
        let lastSport = app.buttons["lab.sport.nfl"]
        XCTAssertTrue(firstSport.waitForExistence(timeout: 15))
        XCTAssertTrue(lastSport.isHittable)
        XCTAssertGreaterThan(lastSport.frame.maxX - firstSport.frame.minX, app.frame.width * 0.9)
        XCTAssertFalse(app.buttons["lab.pad.phoneSize"].exists)
    }

    func testCareerHistoryRefreshesWhileOpen() throws {
        continueAfterFailure = false
        let app = makeApp(teams: ["nhl": "10"])
        app.launchArguments += ["-lab.nhl.pageOrder", "today,stats,standings,players,games,news,social"]
        launch(app)
        app.buttons["lab.sport.nhl"].tap()
        if app.buttons["nhl.pageMenu"].exists {
            app.buttons["nhl.pageMenu"].tap()
            app.buttons["nhl.page.stats"].tap()
        } else { app.buttons["nhl.tab.stats"].tap() }
        selectCurrentStatistics("nhl", in: app)
        let player = app.buttons["nhl.leaders.player.10:bdl-nhl-990000001"]
        XCTAssertTrue(player.waitForExistence(timeout: 20))
        reveal(player, in: app, sport: "nhl")
        player.tap()
        let table = app.descendants(matching: .any)["nhl.players.statsTable"].firstMatch
        let dated = app.descendants(matching: .any)["nhl.players.validity"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 10))
        XCTAssertTrue(dated.waitForExistence(timeout: 5))
        XCTAssertTrue(dated.label.contains("Career history as of"), dated.label)
        XCTAssertTrue(dated.waitForNonExistence(timeout: 35))
        XCTAssertTrue(table.exists)
        let phase = app.segmentedControls["nhl.players.phase"]
        for _ in 0..<12 where !phase.isHittable { app.swipeDown() }
        phase.buttons["Playoffs"].tap()
        let preparing = app.descendants(matching: .any)["nhl.players.careerError"].firstMatch
        XCTAssertTrue(preparing.waitForExistence(timeout: 5))
        XCTAssertTrue(preparing.label.contains("Updating career history"))
        XCTAssertTrue(table.waitForExistence(timeout: 35))
        XCTAssertFalse(preparing.exists)
    }
    func testIsolatedNHLCareerWithAndWithoutSavedStats() async throws {
        guard let raw = ProcessInfo.processInfo.environment["HUB_SHARED_CONFLICT_UI_ORIGIN"],
              raw == ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"],
              let origin = URL(string: raw), origin.scheme == "http", origin.host == "127.0.0.1" else {
            throw XCTSkip("Requires the loopback four-sport fixture with career conflict control enabled")
        }
        continueAfterFailure = false
        @Sendable func fixtureMode(_ value: String) async throws {
            var request = URLRequest(url: origin.appending(path: "__nhl-career-conflict"))
            request.httpMethod = "POST"
            request.setValue(value, forHTTPHeaderField: "x-fixture-mode")
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        }
        addTeardownBlock { try await fixtureMode("healthy") }
        for hasSavedStats in [false, true] {
            try await fixtureMode(hasSavedStats ? "healthy" : "conflict")
            let app = makeApp(teams: ["nhl": "10"])
            app.launchArguments += ["-lab.nhl.pageOrder", "today,stats,standings,players,games,news,social"]
            launch(app)
            app.buttons["lab.sport.nhl"].tap()
            if app.buttons["nhl.pageMenu"].exists {
                app.buttons["nhl.pageMenu"].tap()
                app.buttons["nhl.page.stats"].tap()
            } else {
                app.buttons["nhl.tab.stats"].tap()
            }
            selectCurrentStatistics("nhl", in: app)
            let player = app.buttons["nhl.leaders.player.10:bdl-nhl-990000001"]
            XCTAssertTrue(player.waitForExistence(timeout: 20))
            reveal(player, in: app, sport: "nhl")
            player.tap()
            let table = app.descendants(matching: .any)["nhl.players.statsTable"].firstMatch
            if hasSavedStats {
                XCTAssertTrue(table.waitForExistence(timeout: 20))
                try await fixtureMode("conflict")
                let refresh = app.buttons["Refresh"]
                for _ in 0..<12 where !refresh.isHittable { app.swipeUp() }
                refresh.tap()
            }
            let notice = app.descendants(matching: .any)["nhl.players.sourceConflict"].firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout: 20))
            XCTAssertEqual(table.exists, hasSavedStats)
            XCTAssertEqual(notice.label.contains("last saved update"), hasSavedStats)
            XCTAssertFalse(app.buttons["Retry"].exists)
            let phase = app.segmentedControls["nhl.players.phase"]
            for _ in 0..<12 where !phase.isHittable { app.swipeDown() }
            phase.buttons["Playoffs"].tap()
            XCTAssertTrue(table.waitForExistence(timeout: 20))
            XCTAssertFalse(notice.exists)
            app.buttons["Done"].tap()
            XCTAssertTrue(player.exists)
            app.terminate()
        }
    }

    func testFormerPlayersOpenFromStatisticsAndFantasy() throws { try verifyFormerPlayers(large: false) }
    func testFormerPlayersOpenFromStatisticsAndFantasyAtLargestText() throws { try verifyFormerPlayers(large: true) }
    private func verifyFormerPlayers(large: Bool) throws {
        guard ProcessInfo.processInfo.environment["HUB_FOUR_SPORT_SHARED_UI"] == "1" else {
            throw XCTSkip("Requires the explicitly configured loopback shared-service app")
        }
        continueAfterFailure = false
        let app = makeApp(teams: ["nfl": "17", "mlb": "29", "nhl": "10"])
        for sport in ["nfl", "mlb", "nhl"] {
            app.launchArguments += ["-lab.\(sport).pageOrder", "today,stats,standings,players,games,news,social"]
        }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        launch(app)
        for (sport, team) in [("nfl", "17"), ("mlb", "29"), ("nhl", "10")] {
            app.buttons["lab.sport.\(sport)"].tap()
            if app.buttons["\(sport).pageMenu"].exists {
                app.buttons["\(sport).pageMenu"].tap(); app.buttons["\(sport).page.stats"].tap()
            } else {
                app.buttons["\(sport).tab.stats"].tap()
            }
            selectCurrentStatistics(sport, in: app)
            let former = app.buttons["\(sport).leaders.player.\(team):bdl-\(sport)-990000001"]
            XCTAssertTrue(former.waitForExistence(timeout: 20), "Former season leader missing for \(sport)")
            reveal(former, in: app, sport: sport)
            XCTAssertTrue(former.isHittable); former.tap()
            let table = app.descendants(matching: .any)["\(sport).players.statsTable"].firstMatch
            XCTAssertTrue(table.waitForExistence(timeout: 20), "Former player's regular career missing for \(sport)")
            let phase = app.segmentedControls["\(sport).players.phase"]
            for _ in 0..<4 where !phase.isHittable { app.swipeDown() }
            phase.buttons["Playoffs"].tap()
            XCTAssertTrue(table.waitForExistence(timeout: 20))
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "shared-\(sport)-former-profile-\(large)"; shot.lifetime = .keepAlways; add(shot)
            app.buttons["Done"].tap()
            if sport == "nfl" {
                if app.buttons["nfl.pageMenu"].exists {
                    app.buttons["nfl.pageMenu"].tap()
                    app.buttons["nfl.page.fantasy"].tap()
                } else { app.buttons["nfl.tab.fantasy"].tap() }
                app.buttons["nfl.fantasy.scope.2"].tap()
                let fantasy = app.buttons["nfl.fantasy.player.bdl-nfl-990000002"]
                XCTAssertTrue(fantasy.waitForExistence(timeout: 20))
                reveal(fantasy, in: app, sport: sport)
                XCTAssertTrue(fantasy.isHittable); fantasy.tap()
                XCTAssertTrue(app.staticTexts["No regular season stats reported for this player."].waitForExistence(timeout: 20), "Fantasy-only player's verified empty career missing")
                app.buttons["Done"].tap()
            }
        }
        app.terminate()
    }
    func testXFeedSwitchesOrderBesideTeamPickerAcrossSports() throws {
        guard ProcessInfo.processInfo.environment["HUB_FOUR_SPORT_SHARED_UI"] == "1" else {
            throw XCTSkip("Requires the private four-sport build and published team snapshots")
        }
        continueAfterFailure = false
        let app = makeApp()
        app.launchArguments = ["-hubFourSportMigrationVersion", "1", "-hubFourSportCompletedOnboarding", "YES"]
        launch(app)
        for sport in ["nhl", "mlb", "nba", "nfl"] {
            app.buttons["lab.sport.\(sport)"].tap()
            app.buttons["\(sport).tab.social"].tap()
            let order = app.segmentedControls["lab.social.order"]
            XCTAssertTrue(order.waitForExistence(timeout: 8))
            let team = app.buttons["\(sport).social.chooseTeam"]
            XCTAssertLessThanOrEqual(team.frame.maxX, order.frame.minX + 1)
            XCTAssertLessThan(abs(team.frame.midY - order.frame.midY), 5)
            order.buttons["Recent"].tap()
            let recent = app.scrollViews["lab.social.scroll.recent"]
            let popular = app.scrollViews["lab.social.scroll.popular"]
            let posts = NSPredicate(format: "identifier BEGINSWITH %@", "lab.social.post.")
            let first = recent.descendants(matching: .any).matching(posts).firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 20))
            XCTAssertFalse(popular.exists)
            XCTAssertGreaterThan(first.frame.width, app.frame.width * 0.8)
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "\(sport)-x-recent"
            image.lifetime = .keepAlways
            add(image)
            order.buttons["Most liked"].tap()
            XCTAssertTrue(popular.waitForExistence(timeout: 8))
            XCTAssertFalse(recent.exists)
            let top = popular.descendants(matching: .any).matching(posts).firstMatch
            let empty = popular.staticTexts["No posts with verified likes in the past 24 hours."]
            XCTAssertTrue(top.exists || empty.exists)
            if sport == "nba" {
                let ranked = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                ranked.name = "nba-x-most-liked"
                ranked.lifetime = .keepAlways
                add(ranked)
            }
        }
    }
    func testFourSportStandingsAndKeyFreeSettings() throws { try verify(large: false) }
    func testFourSportStandingsAndKeyFreeSettingsAtLargestText() throws { try verify(large: true) }
    private func verify(large: Bool) throws {
        guard ProcessInfo.processInfo.environment["HUB_FOUR_SPORT_SHARED_UI"] == "1" else {
            throw XCTSkip("Requires the explicitly configured loopback shared-service app")
        }
        continueAfterFailure = false
        let app = makeApp()
        // No NBA_UI_OFFLINE/provider fixture switches: every statistics request
        // must traverse the app's shared-service HTTP transport.
        for sport in ["nba", "nfl", "mlb", "nhl"] {
            app.launchArguments += ["-lab.\(sport).pageOrder", "today,standings,players,games,stats,news,social"]
        }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        launch(app)
        for sport in ["nba", "nfl", "mlb", "nhl"] {
            let selector = app.buttons["lab.sport.\(sport)"]
            XCTAssertTrue(selector.waitForExistence(timeout: 15)); selector.tap()
            if app.buttons["\(sport).pageMenu"].exists {
                app.buttons["\(sport).pageMenu"].tap(); app.buttons["Standings"].tap()
            } else {
                let tab = app.buttons["\(sport).tab.standings"]
                XCTAssertTrue(tab.waitForExistence(timeout: 5)); tab.tap()
            }
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(sport).standing.")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 15), "\(sport) did not receive prepared standings")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "shared-http-\(sport)-standings\(large ? "-large" : "")"; shot.lifetime = .keepAlways; add(shot)
            let settings = app.buttons["\(sport).settings"]
            XCTAssertTrue(settings.isHittable); settings.tap()
            XCTAssertTrue(app.staticTexts["hub.sharedDataStatus"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.secureTextFields["BALLDONTLIE API key"].exists)
            XCTAssertFalse(app.buttons["Save key"].exists)
            let settingsShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            settingsShot.name = "shared-http-\(sport)-settings\(large ? "-large" : "")"; settingsShot.lifetime = .keepAlways; add(settingsShot)
            app.buttons["Done"].tap()
        }
        app.terminate()
    }
    func testCurrentStatisticsAndAllPlayers() throws { try verifyStatistics(large: false) }
    func testCurrentStatisticsAndAllPlayersAtLargestText() throws { try verifyStatistics(large: true) }
    private func verifyStatistics(large: Bool) throws {
        guard ProcessInfo.processInfo.environment["HUB_FOUR_SPORT_SHARED_UI"] == "1" else {
            throw XCTSkip("Requires the explicitly configured loopback shared-service app")
        }
        continueAfterFailure = false
        let app = makeApp()
        for sport in ["nba", "nfl", "mlb", "nhl"] {
            app.launchArguments += ["-lab.\(sport).pageOrder", "today,stats,standings,players,games,news,social"]
        }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        launch(app)
        for sport in ["nba", "nfl", "mlb", "nhl"] {
            let selector = app.buttons["lab.sport.\(sport)"]
            XCTAssertTrue(selector.waitForExistence(timeout: 15)); selector.tap()
            if app.buttons["\(sport).pageMenu"].exists {
                app.buttons["\(sport).pageMenu"].tap(); app.buttons["Stats"].tap()
            } else {
                let tab = app.buttons["\(sport).tab.stats"]
                XCTAssertTrue(tab.waitForExistence(timeout: 5)); tab.tap()
            }
            selectCurrentStatistics(sport, in: app)
            let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(sport).leaders.player.")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20), "Prepared statistics missing for \(sport)")
            let statsShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); statsShot.name = "shared-\(sport)-current-statistics-\(large)"; statsShot.lifetime = .keepAlways; add(statsShot)
            let all = app.segmentedControls["\(sport).leaders.side"].buttons["All Players"]
            XCTAssertTrue(all.waitForExistence(timeout: 5)); all.tap()
            let jersey = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(sport).leaders.jersey.")).firstMatch
            XCTAssertTrue(jersey.waitForExistence(timeout: 15), "Prepared roster missing for \(sport)")
            let rosterShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); rosterShot.name = "shared-\(sport)-all-players-\(large)"; rosterShot.lifetime = .keepAlways; add(rosterShot)
            let player = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(sport).leaders.player.")).firstMatch
            reveal(player, in: app, sport: sport)
            if !player.isHittable {
                let details = XCTAttachment(string: app.debugDescription)
                details.name = "shared-\(sport)-unreachable-player-hierarchy"; details.lifetime = .keepAlways; add(details)
                let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                image.name = "shared-\(sport)-after-player-scroll"; image.lifetime = .keepAlways; add(image)
            }
            XCTAssertTrue(player.isHittable); player.tap()
            let career = app.descendants(matching: .any)[sport == "nba" ? "nba.players.career.regular" : "\(sport).players.statsTable"].firstMatch
            XCTAssertTrue(career.waitForExistence(timeout: 20), "Prepared regular career missing for \(sport)")
            let regularShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); regularShot.name = "shared-\(sport)-career-regular-\(large)"; regularShot.lifetime = .keepAlways; add(regularShot)
            let phase = app.segmentedControls["\(sport).players.phase"]
            for _ in 0..<4 where !phase.isHittable { app.swipeDown() }
            XCTAssertTrue(phase.isHittable); phase.buttons["Playoffs"].tap()
            if sport == "nba" {
                XCTAssertTrue(app.staticTexts["No playoffs stats reported for this player."].waitForExistence(timeout: 15))
            } else {
                XCTAssertTrue(app.descendants(matching: .any)["\(sport).players.statsTable"].firstMatch.waitForExistence(timeout: 15))
            }
            let playoffShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); playoffShot.name = "shared-\(sport)-career-playoffs-\(large)"; playoffShot.lifetime = .keepAlways; add(playoffShot)
            app.buttons["Done"].tap()
            if sport == "nfl" {
                if app.buttons["nfl.pageMenu"].exists {
                    app.buttons["nfl.pageMenu"].tap()
                    app.buttons["nfl.page.fantasy"].tap()
                } else { app.buttons["nfl.tab.fantasy"].tap() }
                let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "nfl.fantasy.player.")).firstMatch
                XCTAssertTrue(result.waitForExistence(timeout: 20), "Prepared Fantasy results missing")
                if !large {
                    for format in ["Half PPR", "Standard", "PPR"] {
                        app.segmentedControls["nfl.fantasy.scoring"].buttons[format].tap()
                        XCTAssertTrue(result.exists)
                    }
                }
                reveal(result, in: app, sport: sport)
                XCTAssertTrue(result.isHittable)
                let fantasyShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); fantasyShot.name = "shared-nfl-fantasy-\(large)"; fantasyShot.lifetime = .keepAlways; add(fantasyShot)
            }
        }
        app.terminate()
    }

    func testFourSportGameDetails() throws { try verifyBoxes(large: false) }
    func testFourSportGameDetailsAtLargestText() throws { try verifyBoxes(large: true) }
    private func verifyBoxes(large: Bool) throws {
        guard ProcessInfo.processInfo.environment["HUB_FOUR_SPORT_SHARED_UI"] == "1" else {
            throw XCTSkip("Requires the explicitly configured loopback shared-service app")
        }
        continueAfterFailure = false
        let app = makeApp()
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        launch(app)
        for sport in ["nba", "nfl", "mlb", "nhl"] {
            let selector = app.buttons["lab.sport.\(sport)"]
            XCTAssertTrue(selector.waitForExistence(timeout: 15)); selector.tap()
            if app.buttons["\(sport).pageMenu"].exists {
                app.buttons["\(sport).pageMenu"].tap(); app.buttons["\(sport).page.today"].tap()
            } else {
                app.buttons["\(sport).tab.today"].tap()
            }
            let game = app.buttons["\(sport).latestGame"]
            XCTAssertTrue(game.waitForExistence(timeout: 20), "Prepared completed game missing for \(sport)")
            for _ in 0..<4 where !game.isHittable { app.swipeUp() }
            XCTAssertTrue(game.isHittable); game.tap()
            let table = app.descendants(matching: .any)["\(sport).box.statistics"].firstMatch
            XCTAssertTrue(table.waitForExistence(timeout: 20), "Prepared game box missing for \(sport)")
            let player = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(sport).box.player.")).firstMatch
            for _ in 0..<5 where !player.isHittable { app.swipeUp() }
            XCTAssertTrue(player.isHittable)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "shared-\(sport)-game-box-\(large)"; shot.lifetime = .keepAlways; add(shot)
            app.buttons["Done"].tap()
        }
        app.terminate()
    }
}
