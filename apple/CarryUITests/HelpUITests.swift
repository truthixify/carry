import XCTest

// No external request. Check the actual app's consent screen while locked.
final class HelpUITests:XCTestCase {
    func testReviewHelpFromSignInAndReturnWithoutSending(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let login=app.buttons["Sign in"].firstMatch
        XCTAssertTrue(login.waitForExistence(timeout:10))
        func visible(_ target:XCUIElement){
            for _ in 0..<4 {
                if target.exists && target.isHittable {break}
                app.swipeUp()
            }
            XCTAssertTrue(target.wait(for:\.isHittable,toEqual:true,timeout:6))
        }
        func tap(_ name:String){
            let button=app.buttons[name].firstMatch
            visible(button)
            XCTAssertTrue(button.isEnabled)
            button.tap()
        }
        tap("help.open")
        XCTAssertTrue(app.buttons["help.status"].firstMatch.waitForExistence(timeout:7))
        XCTAssertFalse(app.buttons["help.lookup"].firstMatch.isEnabled)
        tap("help.compose")
        let details=app.switches["help.details"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout:8))
        XCTAssertEqual(details.value as? String,"0")
        XCTAssertFalse(app.buttons["help.review"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["help.send"].firstMatch.exists)
        let message=app.descendants(matching:.any).matching(identifier:"help.message").firstMatch
        visible(message)
        message.tap()
        message.typeText("My save is waiting.")
        tap("help.endTyping")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:4))
        visible(details)
        details.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
        let preview=app.staticTexts["help.preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout:6))
        XCTAssertTrue(preview.label.contains("Carry build"))
        XCTAssertFalse(preview.label.contains("Waiting for sync"))
        tap("help.review")
        let body=app.staticTexts["help.body"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout:7))
        XCTAssertTrue(body.label.contains("My save is waiting."))
        XCTAssertTrue(body.label.contains("Carry build"))
        let send=app.buttons["help.send"].firstMatch
        visible(send)
        XCTAssertFalse(send.isEnabled)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.navigationBars["Review request"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Help & service status"].firstMatch.waitForExistence(timeout:7))
        tap("Done")
        XCTAssertTrue(login.wait(for:\.isHittable,toEqual:true,timeout:7))
        XCTAssertTrue(app.buttons["Open on-device drafts"].firstMatch.exists)
        app.terminate()
    }
}
