import XCTest
import Foundation

final class FactCardUITests: XCTestCase {
    private var app: XCUIApplication!
    private var root: String { ProcessInfo.processInfo.environment["HUB_UI_FEATURED_ROOT"] ?? "" }
    private var updates: String { ProcessInfo.processInfo.environment["HUB_UI_UPDATE_ROOT"] ?? "" }
    override func setUpWithError() throws {
        continueAfterFailure=false
        app=XCUIApplication(bundleIdentifier:"com.sfrancoe.HubBall")
        app.launchEnvironment=["HUB_API_ROOT":"http://127.0.0.1:1","HUB_DATA_ROOT":"http://127.0.0.1:1/data",
            "HUB_STORY_ROOT":root.replacingOccurrences(of:"/featured-fixture",with:"/fact-library-fixture"),
            "HUB_FEATURED_ROOT":root,"HUB_FEATURED_CACHE_NAME":"fact-"+UUID().uuidString.lowercased(),
            "HUB_FEATURED_ACK_DEFAULTS":"fact-"+UUID().uuidString,"HUB_UPDATE_TEST_BETA":"1",
            "HUB_UPDATE_TEST_BUILD":"133","HUB_UPDATE_TEST_DEFAULTS":"fact-"+UUID().uuidString,
            "HUB_UPDATE_ROOT":updates.replacingOccurrences(of:"/beta-fixture",with:"/beta-disabled-fixture"),
            "HUB_TESTFLIGHT_HANDOFF":"failure"]
        app.launchArguments=["-hubCompletedTeamOnboarding","YES","-hubSelectedTeam","rays","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryL"]
    }
    override func tearDownWithError() throws { app.terminate() }
    private func mode(_ value:String) async throws {
        let url=URL(string:root.replacingOccurrences(of:"/featured-fixture",with:"/featured-fixture-control")+"?mode="+value)!
        let (_,response)=try await URLSession.shared.data(from:url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode,200)
    }
    private func card() {
        XCTAssertTrue(app.staticTexts["fact-card.headline"].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["fact-card.body"].label.contains("Aroldis Chapman’s 103.2 mph in 2016."))
        XCTAssertEqual(app.staticTexts["fact-card.footnote"].label,"Pitch tracking began in 2008.")
        XCTAssertFalse(app.buttons["featured.play"].exists)
        XCTAssertFalse(app.buttons["trajectory.replay"].exists)
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"trajectory.chart").firstMatch.exists)
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"grouped-grid.plot").firstMatch.exists)
    }
    private func dismissCard() {
        let button=app.buttons["fact-card.dismiss"]
        for _ in 0..<16 { if button.isHittable { break };app.scrollViews["fact-card.scroll"].swipeUp() }
        XCTAssertTrue(button.isHittable);button.tap()
    }
    private func landing() {
        XCTAssertTrue(app.staticTexts["fact-card.headline"].waitForNonExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["postseason.landing.title"].waitForExistence(timeout:5))
    }
    private func shot(_ name:String) {
        let image=XCTAttachment(screenshot:XCUIScreen.main.screenshot());image.name=name;image.lifetime = .keepAlways;add(image)
        let tree=XCTAttachment(string:app.debugDescription);tree.name=name+"-tree";tree.lifetime = .keepAlways;add(tree)
    }
    @MainActor func testStaticDismissColdLaunchRevisionAndManualRevisit() async throws {
        try await mode("fact");app.launch();card();shot("fact-card-normal")
        try await Task.sleep(nanoseconds:7_000_000_000);card()
        dismissCard();landing();app.terminate();app.launch();landing()
        app.terminate();try await mode("fact-revised");app.launch();landing()
        app.buttons["stories.open"].tap()
        let link=app.buttons["stories.remote.misiorowski-first-pitch-world-series"]
        for _ in 0..<10 { if link.isHittable { break };app.swipeUp() }
        XCTAssertTrue(link.isHittable);link.tap();card();shot("fact-card-manual")
        dismissCard();XCTAssertTrue(app.buttons["stories.close"].waitForExistence(timeout:5))
    }
    @MainActor func testSwipeAndAToBToARollbackDoNotReoffer() async throws {
        try await mode("fact");app.launch();card();app.swipeDown(velocity:.fast);landing()
        app.terminate();app.launch();landing();app.terminate()
        try await mode("fact-b");app.launch();card();dismissCard();landing();app.terminate()
        try await mode("fact");app.launch();landing()
    }
    @MainActor func testUpdateInstructionsPrecedeFactAndDismissReturnsPostseason() async throws {
        try await mode("fact");app.launchEnvironment["HUB_UPDATE_ROOT"]=updates;app.launch()
        XCTAssertTrue(app.buttons["beta-update.update"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["fact-card.headline"].exists)
        app.buttons["beta-update.update"].tap()
        XCTAssertTrue(app.buttons["beta-update.done"].waitForExistence(timeout:5))
        app.buttons["beta-update.done"].tap();card();dismissCard();landing()
    }
    @MainActor func testLargestTextReducedMotionAndBackgroundKeepFactReadable() async throws {
        try await mode("fact");app.launchEnvironment["HUB_STORY_REDUCE_MOTION"]="1"
        app.launchArguments=["-hubCompletedTeamOnboarding","YES","-hubSelectedTeam","rays","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch();card();shot("fact-card-largest-top")
        let footnote=app.staticTexts["fact-card.footnote"]
        for _ in 0..<14 { if footnote.isHittable { break };app.scrollViews["fact-card.scroll"].swipeUp() }
        XCTAssertTrue(footnote.isHittable);shot("fact-card-largest-footnote")
        XCUIDevice.shared.press(.home);app.activate()
        XCTAssertTrue(app.buttons["fact-card.dismiss"].exists)
        dismissCard();landing()
    }
    @MainActor func testOfflineUnansweredAndInvalidOrExpiredFailClosed() async throws {
        try await mode("fact");app.launch();card();app.terminate()
        try await mode("offline");app.launch();card();app.terminate()
        try await mode("fact-expired");app.launch();landing();app.terminate()
        try await mode("fact-invalid");app.launch();landing()
    }
    @MainActor func testAnimatedHookRetainsPlayDismissAndReplay() async throws {
        try await mode("screening");app.launchEnvironment["HUB_STORY_REDUCE_MOTION"]="1";app.launch()
        XCTAssertTrue(app.buttons["featured.play"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["featured.dismiss"].exists)
        XCTAssertFalse(app.staticTexts["fact-card.headline"].exists)
        app.buttons["featured.play"].tap()
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"trajectory.chart").firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["trajectory.replay"].exists);app.buttons["trajectory.replay"].tap()
        app.buttons["featured.close"].tap();landing()
    }
    @MainActor func testExistingCompactAndStrikeoutManualReplayRemainAvailable() async throws {
        app.launchEnvironment.removeValue(forKey:"HUB_FEATURED_ROOT")
        app.launchEnvironment["HUB_STORY_REDUCE_MOTION"]="1"
        app.launch();shot("bundled-card-before-manual");card();dismissCard();landing();app.buttons["stories.open"].tap()
        let compact=app.buttons["stories.preview.ohtani-compact-local"]
        for _ in 0..<14 { if compact.isHittable { break };app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(compact.isHittable);compact.tap()
        XCTAssertTrue(app.staticTexts["compact.title"].waitForExistence(timeout:5))
        XCTAssertEqual(app.staticTexts["compact.title"].label,"Ohtani’s Two Month Slump")
        XCTAssertTrue(app.staticTexts["compact.value.0.0"].exists)
        XCTAssertTrue(app.buttons["compact.replay"].exists);app.buttons["compact.replay"].tap()
        app.buttons["compact.details"].tap()
        XCTAssertTrue(app.buttons["compact.details.close"].waitForExistence(timeout:5));shot("compact-details-retained")
        app.buttons["compact.details.close"].tap();app.navigationBars.buttons.element(boundBy:0).tap()
        let grid=app.buttons["stories.private.almost-every-out-a-k"]
        for _ in 0..<16 { if grid.isHittable { break };app.scrollViews.firstMatch.swipeDown() }
        XCTAssertTrue(grid.isHittable);grid.tap()
        XCTAssertTrue(app.staticTexts["out-grid.heading"].waitForExistence(timeout:5))
        XCTAssertEqual(app.staticTexts["out-grid.heading"].label,"Wow!")
        XCTAssertTrue(app.buttons["out-grid.replay"].exists);app.buttons["out-grid.replay"].tap();shot("strikeout-grid-retained")
        XCTAssertFalse(app.buttons["private-launch.dismiss"].exists)
    }

}
