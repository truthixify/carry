#if targetEnvironment(simulator) && CARRY_RECOVERY
import XCTest

extension HandoffTests {
    // These routes are only compiled for a disposable development account.
    // In particular this test cannot reach a hosted workspace.
    func testDeleteFromSettingsAndReadReceiptAfterLaunch() throws {
        try signIn()
        func reveal(_ target:XCUIElement) {
            for _ in 0..<8 where !target.exists || !target.isHittable {app.swipeUp()}
        }
        func tap(_ identifier:String,scroll:Bool=false) {
            let target=app.buttons[identifier].firstMatch
            if scroll {reveal(target)}
            XCTAssertTrue(target.wait(for:\.isHittable,toEqual:true,timeout:12))
            XCTAssertTrue(target.wait(for:\.isEnabled,toEqual:true,timeout:8))
            target.tap()
        }
        tap("Account & devices")
        tap("account.data")
        let open=app.buttons["removal.open"].firstMatch
        XCTAssertTrue(app.buttons["region.open"].firstMatch.waitForExistence(timeout:9))
        tap("usage.open",scroll:true)
        XCTAssertTrue(app.navigationBars["Usage & limits"].firstMatch.waitForExistence(timeout:9))
        tap("usage.refresh")
        let files=app.descendants(matching:.any).matching(identifier:"usage.files").firstMatch
        XCTAssertTrue(files.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["usage.refresh"].firstMatch.wait(for:\.isEnabled,toEqual:true,timeout:8))
        app.navigationBars["Usage & limits"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Account & data"].firstMatch.waitForExistence(timeout:9))
        let download=app.buttons["Download my data"].firstMatch
        reveal(download)
        XCTAssertTrue(download.wait(for:\.isHittable,toEqual:true,timeout:9))
        tap("removal.open",scroll:true)
        XCTAssertTrue(app.navigationBars["Delete account"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["removal.confirm"].firstMatch.exists)
        tap("removal.verify",scroll:true)
        let confirm=app.buttons["removal.confirm"].firstMatch
        XCTAssertTrue(app.buttons["removal.verify"].firstMatch.waitForNonExistence(timeout:12))
        reveal(confirm)
        XCTAssertTrue(confirm.waitForExistence(timeout:12))
        XCTAssertFalse(confirm.isEnabled)
        tap("removal.cancel",scroll:true)
        reveal(open)
        XCTAssertTrue(open.waitForExistence(timeout:12))
        tap("removal.open",scroll:true)
        tap("removal.verify",scroll:true)
        XCTAssertTrue(app.buttons["removal.verify"].firstMatch.waitForNonExistence(timeout:12))
        reveal(confirm)
        XCTAssertTrue(confirm.waitForExistence(timeout:12))
        XCTAssertFalse(confirm.isEnabled)
        let toggle=app.switches["removal.projects"].firstMatch
        XCTAssertTrue(toggle.wait(for:\.isHittable,toEqual:true,timeout:10))
        toggle.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
        tap("removal.confirm",scroll:true)
        XCTAssertTrue(app.buttons["removal.status"].firstMatch.waitForExistence(timeout:20))
        XCTAssertFalse(app.buttons["Account & devices"].firstMatch.exists)
        app.terminate()
        app.launch()
        tap("removal.status")
        XCTAssertTrue(app.navigationBars["Deletion status"].firstMatch.waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["Workspace cleared on this device"].firstMatch.waitForExistence(timeout:10))
        let issued=app.staticTexts["removal.privateReference"].firstMatch
        XCTAssertTrue(issued.waitForExistence(timeout:6))
        let reference=issued.label
        XCTAssertEqual(reference.count,36)
        tap("removal.refresh",scroll:true)
        XCTAssertTrue(app.buttons["removal.refresh"].firstMatch.wait(for:\.isEnabled,toEqual:true,timeout:8))
        tap("Done")
        XCTAssertTrue(app.buttons["Sign in"].firstMatch.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["Open on-device drafts"].firstMatch.exists)
        XCTAssertFalse(editor.exists)

        tap("help.open",scroll:true)
        tap("removal.lookupOpen",scroll:true)
        let input=app.secureTextFields["removal.reference"].firstMatch
        let lookup=app.buttons["removal.lookup"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:8))
        XCTAssertFalse(lookup.isEnabled)
        input.tap()
        input.typeText(reference)
        tap("removal.lookup")
        let result=app.descendants(matching:.any).matching(identifier:"removal.closed").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout:10))
        XCTAssertFalse(app.staticTexts["Workspace cleared on this device"].exists)
        XCTAssertFalse(app.staticTexts["removal.privateReference"].exists)
        tap("removal.clear")
        XCTAssertTrue(result.waitForNonExistence(timeout:6))
        XCTAssertFalse(lookup.isEnabled)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Sign in"].firstMatch.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["removal.status"].firstMatch.exists)
        XCTAssertFalse(editor.exists)
    }
}
#endif
