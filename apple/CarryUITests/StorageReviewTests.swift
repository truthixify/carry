import XCTest

final class StorageReviewTests:XCTestCase {
    func testReviewGuestStorageAndReturnToTheSameDrafts() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2) {guest.tap()}
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:1) {back.tap()}
        let today=app.buttons["Today"].firstMatch
        if today.waitForExistence(timeout:1) {today.tap()}
        let device=app.buttons["This device"].firstMatch
        let sidebar=app.buttons["Show Sidebar"].firstMatch
        if !device.waitForExistence(timeout:1),sidebar.exists {sidebar.tap()}
        app.revealRow(device);device.tap()
        XCTAssertTrue(app.navigationBars["This device"].waitForExistence(timeout:6))
        let review=app.buttons["storage.review"].firstMatch
        app.revealRow(review);review.tap()
        XCTAssertTrue(app.navigationBars["Device storage"].waitForExistence(timeout:5))
        let counts=app.descendants(matching:.any).matching(identifier:"storage.notebook").firstMatch
        let protected=app.staticTexts.matching(NSPredicate(format:"label == %@", "Drafts, imports and recordings are kept.")).firstMatch
        XCTAssertTrue(counts.waitForExistence(timeout:4))
        app.revealRow(protected)
        XCTAssertEqual(protected.identifier,"storage.protected")
        XCTAssertFalse(app.buttons["Review removal"].exists)
        XCTAssertFalse(app.buttons["Remove downloads"].exists)
        let pending=app.buttons["Review pending changes"].firstMatch
        app.revealRow(pending);pending.tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout:6))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label ==[c] %@", "On this device")).firstMatch.waitForExistence(timeout:5))
    }
}
