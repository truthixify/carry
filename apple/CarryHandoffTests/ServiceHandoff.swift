#if targetEnvironment(simulator) && !CARRY_RECOVERY
import XCTest

extension HandoffTests {
    // Only after the fixture account has synced the iPad edit. Do not
    // submit a support message, change an account or open private notes.
    func testReadServiceAndUsageInHandoff() {
        waitForText(first+second)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        func tap(_ name:String,scroll:Bool=false) {
            let button=app.buttons[name].firstMatch
            if scroll {
                for _ in 0..<5 {
                    if button.exists && button.isHittable {break}
                    app.swipeUp()
                }
            }
            XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:10))
            button.tap()
        }
        tap("Account & devices")
        tap("help.open")
        tap("help.status")
        let live=app.descendants(matching:.any).matching(NSPredicate(format:"label == %@","Carry is reachable")).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout:20))
        XCTAssertFalse(app.buttons["help.send"].firstMatch.exists)
        app.navigationBars["Help & service status"].buttons.firstMatch.tap()
        tap("account.data")
        XCTAssertTrue(app.buttons["region.open"].firstMatch.waitForExistence(timeout:15))
        tap("usage.open",scroll:true)
        XCTAssertTrue(app.navigationBars["Usage & limits"].firstMatch.waitForExistence(timeout:9))
        let storage=app.descendants(matching:.any).matching(identifier:"usage.files").firstMatch
        XCTAssertTrue(storage.waitForExistence(timeout:9))
        tap("usage.refresh")
        XCTAssertTrue(app.buttons["usage.refresh"].firstMatch.wait(for:\.isEnabled,toEqual:true,timeout:14))
        XCTAssertTrue(storage.exists)
        XCTAssertFalse(app.staticTexts["Couldn’t refresh usage. The last checked totals are still shown."].firstMatch.exists)
        app.terminate()
    }
}
#endif
