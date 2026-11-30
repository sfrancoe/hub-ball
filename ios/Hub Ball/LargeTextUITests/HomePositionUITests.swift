import XCTest

@MainActor final class HomePositionUITests: XCTestCase {
    func testSectionPositionsAcrossLeagues() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES", "-lab.mlb.team", "2", "-lab.nhl.team", "1", "-lab.nba.team", "2", "-lab.nfl.team", "17", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launchEnvironment["HUB_API_ROOT"] = ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"]
        app.launch()
        let headers = ["homeSchedule.header", "homeStandings.scope", "home.leaders.header",
                       "home.headlines.header", "home.posts.header"]
        var positions = [String: CGPoint]()
        for league in ["mlb", "nhl", "nba", "nfl", "mlb"] {
            let leagueButton = app.buttons["lab.pad.sport.\(league)"]
            XCTAssertTrue(leagueButton.waitForExistence(timeout: 15))
            leagueButton.tap()
            XCTAssertTrue(leagueButton.isSelected)
            for header in headers {
                let element = app.descendants(matching: .any)["lab.pad.\(header)"].firstMatch
                XCTAssertTrue(element.waitForExistence(timeout: 10), "\(league) \(header)")
                let frame = element.frame
                XCTAssertFalse(frame.isEmpty, "\(league) \(header)")
                let point = frame.origin
                if let first = positions[header] {
                    XCTAssertEqual(point.x, first.x, accuracy: 1, "\(league) \(header) horizontal position")
                    XCTAssertEqual(point.y, first.y, accuracy: 1, "\(league) \(header) vertical position")
                }
                positions[header] = positions[header] ?? point
            }
            if app.frame.width >= 820 {
                let games = try XCTUnwrap(positions["homeSchedule.header"])
                let standings = try XCTUnwrap(positions["homeStandings.scope"])
                XCTAssertEqual(games.y, standings.y, accuracy: 4)
                XCTAssertLessThan(games.x, standings.x)
                let gamesWidth = app.descendants(matching: .any)["lab.pad.homeSchedule"].firstMatch.frame.width
                XCTAssertGreaterThan(gamesWidth, app.segmentedControls["lab.pad.homeStandings.scope"].frame.width)
                let leaders = try XCTUnwrap(positions["home.leaders.header"])
                let headlines = try XCTUnwrap(positions["home.headlines.header"])
                let posts = try XCTUnwrap(positions["home.posts.header"])
                XCTAssertLessThan(games.y, leaders.y)
                XCTAssertLessThan(leaders.y, headlines.y)
                XCTAssertEqual(headlines.y, posts.y, accuracy: 1)
                XCTAssertLessThan(headlines.x, posts.x)
            }
            let picker = app.segmentedControls["lab.pad.homeStandings.scope"]
            let team = ["mlb": "2", "nhl": "1", "nba": "2", "nfl": "17"][league]!
            for (index, scope) in ["division", "conference", "division"].enumerated() {
                let segment = picker.buttons.element(boundBy: index % 2)
                segment.tap()
                XCTAssertTrue(segment.isSelected)
                let selectedTeam = app.buttons["\(league).pad.homeStanding.\(scope).\(team)"]
                XCTAssertTrue(selectedTeam.waitForExistence(timeout: 10))
                XCTAssertTrue(selectedTeam.isSelected)
            }
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(league)-Home"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
