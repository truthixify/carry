#if CARRY_RECOVERY && targetEnvironment(simulator)
import XCTest

extension HandoffTests {
    private func findLocally(_ words:String) {
        navigationMenu("Search workspace")
        let local=app.segmentedControls.buttons["This device"].firstMatch
        XCTAssertTrue(local.wait(for:\.isHittable,toEqual:true,timeout:8))
        local.tap()
        let field=app.textFields["device-search.query"].firstMatch
        XCTAssertTrue(field.wait(for:\.isHittable,toEqual:true,timeout:6))
        field.tap()
        field.typeText(words)
        if app.keyboards.buttons["Search"].firstMatch.isHittable {app.keyboards.buttons["Search"].firstMatch.tap()}
        XCTAssertFalse(app.textFields["Find in workspace"].firstMatch.exists)
    }
    func testSearchDraftWithoutSendingQuery() throws {
        let extra=" Cedar."
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2){back.tap()}
        if app.buttons["Sign in"].firstMatch.waitForExistence(timeout:2) {try testCreateOnPhone()}
        XCTAssertTrue(editor.waitForExistence(timeout:8))
        if editor.value as? String==first {
            editor.coordinate(withNormalizedOffset:CGVector(dx:0.9,dy:0.7)).tap()
            editor.typeText(extra)
            if app.buttons["Done"].firstMatch.exists {app.buttons["Done"].firstMatch.tap()}
        }
        waitForText(first+extra)
        app.terminate()
        app.launchResumingNote()
        waitForText(first+extra)
        findLocally("Cedar")
        let match=app.buttons["device-search.open"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout:8))
        XCTAssertTrue(match.label.contains("Cedar"))
        XCTAssertTrue(match.label.contains("Drafts"))
        if !match.isHittable {app.swipeUp()}
        match.tap()
        XCTAssertTrue(back.waitForExistence(timeout:9))
        XCTAssertTrue(app.buttons["Insert section"].firstMatch.exists)
        back.tap()
        waitForText(first+extra)
        XCTAssertTrue(app.buttons["Save to workspace"].firstMatch.waitForExistence(timeout:7))
    }
    func testSearchAcceptedTextOnlyOnTablet() throws {
        try signIn()
        waitForText(first)
        findLocally("Cedar")
        let noResults=app.staticTexts["No matching items in this search."].firstMatch
        XCTAssertTrue(noResults.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["device-search.open"].firstMatch.exists)
        let field=app.textFields["device-search.query"].firstMatch
        field.tap()
        field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:5)+"reading")
        if app.keyboards.buttons["Search"].firstMatch.isHittable {app.keyboards.buttons["Search"].firstMatch.tap()}
        let match=app.buttons["device-search.open"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout:8))
        XCTAssertTrue(match.label.lowercased().contains("reading"))
        XCTAssertTrue(match.label.contains("Notes"))
        if !match.isHittable {app.swipeUp()}
        match.tap()
        let back=app.buttons["Back to note"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["Insert section"].firstMatch.exists)
        back.tap()
        waitForText(first)
        XCTAssertFalse(app.buttons["Save to workspace"].firstMatch.exists)
    }
}
#endif
