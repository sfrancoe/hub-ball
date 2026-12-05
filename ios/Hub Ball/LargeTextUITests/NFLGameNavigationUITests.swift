import XCTest

@MainActor final class NFLGameNavigationUITests: XCTestCase {
    func testNFLGameNamesOpenTheirBoxScores() throws { try verify(large: false) }
    func testNFLGameNamesOpenTheirBoxScoresAtLargestText() throws { try verify(large: true) }

    private func verify(large: Bool) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall.ColorPreview")
        app.launchEnvironment = ["HUB_API_ROOT": "http://127.0.0.1:8786", "NBA_UI_OFFLINE": "1", "NBA_UI_ISOLATED_CACHE": "1"]
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.sport", "NFL", "-lab.nfl.team", "17",
                               "-UIPreferredContentSizeCategoryName", large ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryL"]
        app.launch()
        func select(_ page: String) {
            if large { app.buttons["nfl.pageMenu"].tap(); app.buttons["nfl.page.\(page)"].tap() }
            else { app.buttons["nfl.tab.\(page)"].tap() }
        }
        func showBox(_ button: XCUIElement) {
            XCTAssertTrue(button.waitForExistence(timeout: 15))
            for _ in 0..<5 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable)
            button.tap()
            XCTAssertTrue(app.descendants(matching: .any)["nfl.box.statistics"].firstMatch.waitForExistence(timeout: 15), "Tapping a game name must open its box score")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "NFL box from game name"; shot.lifetime = .keepAlways; add(shot)
            app.buttons["Done"].tap()
        }
        select("today")
        showBox(app.buttons["nfl.homeOpponent.bdl-nfl-1392216"])
        select("games")
        showBox(app.buttons["nfl.gameTeam.26"].firstMatch)
        XCTAssertTrue(app.buttons["nfl.games.chooseTeam"].value as? String == "New England Patriots")
        app.buttons["nfl.games.scope.2"].tap()
        showBox(app.buttons["nfl.gameTeam.17"].firstMatch)
        XCTAssertTrue(app.buttons["nfl.games.chooseTeam"].value as? String == "New England Patriots")
        showBox(app.buttons["nfl.gameTeam.26"].firstMatch)
    }
}
