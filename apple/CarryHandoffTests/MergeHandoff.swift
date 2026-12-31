#if targetEnvironment(simulator)
import XCTest

extension HandoffTests {
    private var acceptedReading:String {first+second}
    private var proposedReading:String {first+third}
    private var combinedReadings:String {acceptedReading+"\n\n"+proposedReading}

    // Keep a local edit based on revision 1, then let the other device save.
    func testBeginConcurrentReadingOnPhone() throws {
        try testCreateOnPhone()
        waitForRevision(1,by:"iPhone")
        editor.coordinate(withNormalizedOffset:CGVector(dx:0.97,dy:0.8)).tap()
        editor.typeText(third)
        waitForText(proposedReading)
        if app.buttons["Done"].firstMatch.exists {app.buttons["Done"].firstMatch.tap()}
        XCTAssertTrue(app.buttons["Save to workspace"].firstMatch.waitForExistence(timeout:8))
        app.terminate()
    }

    func testReviewAndCombineReadingsOnPhone() {
        waitForText(proposedReading)
        let submit=app.buttons["Save to workspace"].firstMatch
        XCTAssertTrue(submit.wait(for:\.isEnabled,toEqual:true,timeout:12))
        submit.tap()
        let screen=app.navigationBars["Review changes"].firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout:20))
        XCTAssertTrue(app.staticTexts[acceptedReading].firstMatch.waitForExistence(timeout:8))
        XCTAssertTrue(sharingElement(app.staticTexts[proposedReading].firstMatch).exists)
        sharingButton("Combine edits")
        let save=app.buttons["Save combined version"].firstMatch
        let choice=sharingElement(app.switches["review.keepOriginals"].firstMatch)
        XCTAssertEqual(choice.value as? String,"1")
        XCTAssertTrue(sharingElement(save).isEnabled)
        save.tap()
        XCTAssertTrue(screen.waitForNonExistence(timeout:20))
        waitForText(combinedReadings)
        waitForRevision(3,by:"iPhone")
        XCTAssertFalse(app.buttons["Review"].exists)
        app.terminate()
    }

    func testReadBothOriginalsAndLock() {
        waitForText(combinedReadings)
        waitForRevision(3,by:"iPhone")
        XCTAssertFalse(app.buttons["Review"].exists)
        app.buttons["Note options"].firstMatch.tap()
        let history=app.buttons["History"].firstMatch
        XCTAssertTrue(history.wait(for:\.isHittable,toEqual:true,timeout:6))
        history.tap()
        sharingButton("history.originals.3")
        let screen=app.navigationBars["Original wordings"].firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts[acceptedReading].firstMatch.waitForExistence(timeout:12))
        XCTAssertTrue(sharingElement(app.staticTexts[proposedReading].firstMatch).exists)
        XCTAssertTrue(sharingElement(app.staticTexts[combinedReadings].firstMatch).exists)
        screen.buttons.firstMatch.tap()
        let close=app.buttons["Close"].firstMatch
        XCTAssertTrue(close.wait(for:\.isHittable,toEqual:true,timeout:6))
        close.tap()
        waitForText(combinedReadings)
        signOutAndLock()
    }
}
#endif
