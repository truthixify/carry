import XCTest

// In the actual app, preview choices in the local workspace, back out without
// saving, then check the private lookup without sending a reference.
final class LocalSettingsTests:XCTestCase {
    func testLargeTextReplyPreviewAndInvalidPrivateReference(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US",
                             "-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2) {guest.tap()}
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2) {back.tap()}
        let today=app.buttons["Today"].firstMatch
        if today.waitForExistence(timeout:2) && today.isHittable {today.tap()}
        let device=app.buttons["This device"].firstMatch
        let sidebar=app.buttons["Show Sidebar"].firstMatch
        if !device.waitForExistence(timeout:2),sidebar.exists {sidebar.tap()}
        app.revealRow(device);device.tap()
        XCTAssertTrue(app.navigationBars["This device"].firstMatch.waitForExistence(timeout:12))
        func press(_ id:String,file:StaticString=#filePath,line:UInt=#line){
            let action=app.buttons[id].firstMatch
            app.revealRow(action,file:file,line:line)
            XCTAssertTrue(action.isEnabled,file:file,line:line)
            action.tap()
        }
        press("region.open")
        let nav=app.navigationBars["Language & region"].firstMatch
        XCTAssertTrue(nav.waitForExistence(timeout:12))
        let appLanguage=app.buttons["region.language"].firstMatch
        XCTAssertTrue(appLanguage.waitForExistence(timeout:10))
        let initial=appLanguage.value as? String
        press("region.replies")
        let arabic=app.buttons["العربية"].firstMatch
        XCTAssertTrue(arabic.wait(for:\.isHittable,toEqual:true,timeout:10))
        arabic.tap()
        let sample=app.staticTexts["region.replySample"].firstMatch
        app.revealRow(sample)
        XCTAssertEqual(sample.label,"أيّ أصل تقصد؟ ما زالت هذه النتائج منفصلة.")
        let bounds=app.frame.insetBy(dx:-1,dy:-1)
        XCTAssertGreaterThanOrEqual(sample.frame.minX,bounds.minX)
        XCTAssertLessThanOrEqual(sample.frame.maxX,bounds.maxX)
        app.revealRow(appLanguage,up:false)
        XCTAssertEqual(appLanguage.value as? String,initial)
        nav.buttons.firstMatch.tap()
        press("help.open")
        press("removal.lookupOpen")
        let input=app.secureTextFields["removal.reference"].firstMatch
        let submit=app.buttons["removal.lookup"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:12))
        XCTAssertTrue(submit.waitForExistence(timeout:10))
        XCTAssertFalse(submit.isEnabled)
        input.tap()
        input.typeText("abc\n")
        XCTAssertFalse(submit.isEnabled)
        press("removal.clear")
        XCTAssertFalse(submit.isEnabled)
        XCTAssertFalse(app.buttons["removal.clear"].exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.terminate()
    }
}
