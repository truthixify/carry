import XCTest

final class PhoneNavigationTests:XCTestCase {
    func testOpenACopyInAnotherIPadWindow() throws {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launch()
        if UIDevice.current.userInterfaceIdiom != .pad {
            XCTAssertFalse(app.buttons["Note windows"].exists)
            return
        }
        let back=app.buttons["Back to note"]
        if back.waitForExistence(timeout:2) {back.tap()}
        app.buttons["New note"].firstMatch.tap()
        XCTAssertTrue(back.waitForExistence(timeout:6))
        back.tap()
        let note=app.textViews["Note text"].firstMatch
        note.tap()
        note.typeText("Copied field report")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Note windows"].firstMatch.tap()
        let copy=app.buttons["Copy local note to new window"]
        XCTAssertTrue(copy.waitForExistence(timeout:4))
        copy.tap()
        let copies=app.textViews.matching(identifier:"Note text").matching(NSPredicate(format:"value == 'Copied field report'"))
        let wait=XCTNSPredicateExpectation(predicate:NSPredicate(format:"count >= 2"),object:copies)
        XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:10),.completed)
        let edit=copies.element(boundBy:0)
        edit.tap()
        edit.typeText(" North")
        XCTAssertEqual(copies.count,1)
    }
    func testDraftStaysInPlaceAcrossTodayReviewAndCapture() throws {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .pad {
            let back=app.buttons["Back to note"]
            if back.waitForExistence(timeout:1) {back.tap()}
            app.buttons["New note"].firstMatch.tap()
            XCTAssertTrue(back.waitForExistence(timeout:5))
            XCTAssertFalse(app.buttons["Today"].exists)
            XCTAssertFalse(app.buttons["Capture"].exists)
            XCTAssertTrue(app.buttons["Notebook pages"].isHittable)
            back.tap()
            XCTAssertTrue(app.buttons["Write"].waitForExistence(timeout:5))
            return
        }
        let text=app.textViews["Note text"]
        let start=app.buttons["Back to note"]
        if start.waitForExistence(timeout:1) {start.tap()}
        app.buttons["New note"].firstMatch.tap()
        XCTAssertTrue(text.waitForExistence(timeout:6))
        text.tap()
        text.typeText("River depth 12")
        if app.buttons["Done"].firstMatch.exists {app.buttons["Done"].firstMatch.tap()}
        let today=app.buttons["Today"]
        XCTAssertTrue(today.waitForExistence(timeout:8))
        today.tap()
        let resume=app.buttons["Continue note"]
        XCTAssertTrue(resume.waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["Open a file"].exists)
        app.buttons["Capture"].tap()
        XCTAssertTrue(app.buttons["Scan a page"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["Record voice note"].exists)
        app.buttons["Close"].tap()
        app.buttons["Review and alerts"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout:5))
        app.buttons["Close"].tap()
        app.buttons["Spaces"].tap()
        XCTAssertTrue(app.navigationBars["Carry"].waitForExistence(timeout:5))
        today.tap()
        resume.tap()
        XCTAssertTrue(text.waitForExistence(timeout:6))
        XCTAssertEqual(text.value as? String,"River depth 12")
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(text.waitForExistence(timeout:9))
        XCTAssertEqual(text.value as? String,"River depth 12")
    }
}
