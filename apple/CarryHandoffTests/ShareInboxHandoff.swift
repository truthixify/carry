#if targetEnvironment(simulator)
import XCTest

// Use a disposable simulator and the project variant with CarryShare embedded.
final class ShareInboxHandoff:XCTestCase {
    func testShareSheetKeepsAReviewedCopyAcrossRelaunch() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launch()
        let back=app.buttons["Back to note"]
        if back.waitForExistence(timeout:1) {back.tap()}
        let fresh=app.buttons["New note"].firstMatch
        XCTAssertTrue(fresh.waitForExistence(timeout:8))
        fresh.tap()
        if back.waitForExistence(timeout:1) {back.tap()}
        let edit=app.textViews["Note text"]
        XCTAssertTrue(edit.waitForExistence(timeout:6))
        let text="Study the reeds at low tide"
        edit.tap()
        edit.typeText(text)
        if app.buttons["Done"].exists {app.buttons["Done"].firstMatch.tap()}
        app.buttons["Note options"].tap()
        let action=app.buttons["Share text"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout:8))
        action.tap()
        let shared=app.descendants(matching:.any).matching(NSPredicate(format:"label == 'Carry' AND identifier != 'BackButton'"))
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label == 'Save to Files'")).firstMatch.waitForExistence(timeout:10))
        let offered=shared.allElementsBoundByIndex.first(where:{$0.isHittable})
        guard let offered else {
            XCTFail("No visible Carry destination in the system share sheet.")
            return
        }
        offered.tap()
        let keep=app.buttons["Keep on this device"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout:12))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch.exists)
        keep.tap()
        XCTAssertTrue(keep.waitForNonExistence(timeout:8))
        app.terminate()
        app.launch()
        let presented=app.navigationBars["Review file"].firstMatch.waitForExistence(timeout:12)
        if !presented {add(XCTAttachment(screenshot:app.screenshot()))}
        XCTAssertTrue(presented)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch.exists)
        XCTAssertTrue(app.buttons["Remove from this device"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Send to workspace"].exists)
    }
}
#endif
