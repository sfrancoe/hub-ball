import XCTest

@MainActor final class HomePositionUITests: XCTestCase {
    func testSectionPositionsAcrossLeagues() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "com.sfrancoe.HubBall")
        app.launchArguments = ["-hubFourSportCompletedOnboarding", "YES"]
        app.launchEnvironment["HUB_API_ROOT"] = ProcessInfo.processInfo.environment["HUB_UI_API_ROOT"]
        app.launch()
        let headers = ["homeSchedule.header", "homeStandings.division", "home.leaders.header",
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
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(league)-Home"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
