import XCTest

// Run on signed-out dedicated simulators. No typing, sign-in, draft access,
// persistent language override or system-wide accessibility setting needed.
final class RegionUITests:XCTestCase {
    func testSignedOutControlsInFrenchAndArabicWithLargeText() {
        continueAfterFailure=false
        let app=XCUIApplication()
        for (locale,signIn,guest) in [("fr_FR","Se connecter","Ouvrir les brouillons de cet appareil"),
                                      ("ar_EG","تسجيل الدخول","فتح المسودات على الجهاز")] {
            app.launchArguments=["-AppleLanguages","("+String(locale.prefix(2))+")","-AppleLocale",locale,
                                 "-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
            app.launch()
            let login=app.buttons[signIn].firstMatch
            let local=app.buttons[guest].firstMatch
            XCTAssertTrue(login.waitForExistence(timeout:9))
            XCTAssertEqual(app.buttons.matching(identifier:signIn).count,1)
            XCTAssertFalse(app.webViews.firstMatch.exists)
            XCTAssertTrue(local.waitForExistence(timeout:6))
            for button in [login,local] {
                if !button.isHittable {app.swipeUp()}
                XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:4))
                let bounds=app.frame.insetBy(dx:-1,dy:-1)
                XCTAssertGreaterThanOrEqual(button.frame.minX,bounds.minX)
                XCTAssertLessThanOrEqual(button.frame.maxX,bounds.maxX)
                XCTAssertTrue(button.frame.height>=44)
            }
            XCTAssertFalse(login.frame.intersects(local.frame))
            app.terminate()
        }
    }
}
