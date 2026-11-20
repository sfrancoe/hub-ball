import XCTest

@MainActor final class FourSportUpgradeUITests: XCTestCase {
    private func launch(team: String? = nil, large: Bool = false) -> XCUIApplication {
        if !large { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["HUB_FOUR_SPORT_UI_TESTS"] = "1"
        let origin = ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"] ?? "http://127.0.0.1:1"
        app.launchEnvironment["HUB_API_ROOT"] = origin
        app.launchEnvironment["HUB_DATA_ROOT"] = origin + "/data"
        app.launchArguments = ["-reset-four-sport-onboarding", "-UIPreferredContentSizeCategoryName",
            large ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryL"]
        if let team { app.launchArguments += ["-hubSelectedTeam", team, "-hubCompletedTeamOnboarding", "YES"] }
        app.launch()
        return app
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<30 {
            guard element.exists else { app.swipeUp(); continue }
            let frame = element.frame
            let next = app.buttons["hub.onboarding.continue"]
            let bottom = next.exists ? next.frame.minY : app.frame.maxY
            if element.isHittable, frame.minY >= 10, frame.maxY <= bottom { return }
            if element.exists, frame.minY < app.frame.maxY * 2 {
                // A partly clipped picker can be "hittable" while its center
                // lies above the screen. Bring the whole control into view.
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: frame.minY < 10 ? 0.7 : 0.3))
                start.press(forDuration: 0.05, thenDragTo: end,
                    withVelocity: .slow, thenHoldForDuration: 0.5)
            } else { app.swipeUp() }
        }
        XCTFail("Onboarding control could not be brought fully into view")
    }

    func testFreshInstallChoosesATeamAndShowsAllFourSports() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Choose your team"].waitForExistence(timeout: 10))
        capture("four-sport-welcome-default")
        let team = app.buttons["hub.onboarding.team.mlb.2"]
        reveal(team, app: app); team.tap()
        app.buttons["hub.onboarding.continue"].tap()
        let leagues = ["nhl", "mlb", "nba", "nfl"]
        var previousRightEdge: CGFloat = 0
        for league in leagues {
            let button = app.buttons["lab.sport.\(league)"]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            XCTAssertGreaterThanOrEqual(button.frame.minX, previousRightEdge)
            previousRightEdge = button.frame.maxX
        }
        capture("four-sport-home-after-onboarding")
        for league in leagues {
            app.buttons["lab.sport.\(league)"].tap()
            XCTAssertTrue(app.buttons["\(league).tab.today"].waitForExistence(timeout: 5))
        }
    }

    func testExistingYankeesSelectionIsPreservedAndSettingsAreKeyFree() {
        let app = launch(team: "new-york")
        let settings = app.buttons["mlb.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10)); settings.tap()
        let team = app.buttons["mlb.settingsTeam"]
        XCTAssertTrue(team.waitForExistence(timeout: 5)); XCTAssertTrue(team.label.contains("New York Yankees"))
        XCTAssertEqual(app.secureTextFields.count, 0)
        XCTAssertTrue(app.staticTexts["Statistics are delivered by Hub Ball. No API key is needed."].exists)
        capture("four-sport-upgrade-yankees-settings")
        let about = app.buttons["lab.about"]
        reveal(about, app: app); about.tap()
        XCTAssertTrue(app.navigationBars["About Hub Ball"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.secureTextFields.count, 0)
        capture("four-sport-original-about")
    }

    func testLargeTextWelcomeCanCompleteInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch(large: true)
        XCTAssertTrue(app.staticTexts["Choose your team"].waitForExistence(timeout: 10))
        capture("four-sport-welcome-large-landscape")
        let picker = app.descendants(matching: .any).matching(identifier: "hub.onboarding.sport").firstMatch
        reveal(picker, app: app); picker.tap()
        let nba = app.buttons["NBA"].firstMatch
        if !nba.waitForExistence(timeout: 5) {
            capture("four-sport-large-sport-menu")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "four-sport-large-sport-menu-hierarchy"
            hierarchy.lifetime = .keepAlways; add(hierarchy)
        }
        XCTAssertTrue(nba.exists, "Sport menu must expose the NBA selection")
        guard nba.exists else { return }
        nba.tap()
        let team = app.buttons["hub.onboarding.team.nba.2"]
        reveal(team, app: app); team.tap()
        let next = app.buttons["hub.onboarding.continue"]
        XCTAssertTrue(next.isHittable); next.tap()
        XCTAssertTrue(app.buttons["lab.sport.nba"].waitForExistence(timeout: 10))
        capture("four-sport-home-large-landscape")
    }
}
