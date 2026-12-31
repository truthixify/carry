#if targetEnvironment(simulator)
import XCTest

// Opt-in, reserved staging accounts only. Never target a personal account,
// type outside the system session or collect screenshots of sign-in fields.
struct HostedAccountTest {
    let app:XCUIApplication
    func open(second:Bool=false) throws {
        let test=ProcessInfo.processInfo.environment
        let suffix=second ? "_OTHER":""
        let user=try XCTUnwrap(test["CARRY_HANDOFF_USER"+suffix])
        let password=try XCTUnwrap(test["CARRY_HANDOFF_PASS"+suffix])
        guard user.hasPrefix("carry-ink-"),user.hasSuffix("@carry-notebook.test") else {
            XCTFail("Use a disposable hosted staging identity for this test.")
            return
        }
        let button=app.buttons["Sign in"].firstMatch
        XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:8))
        button.tap()
        let web=app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout:20))
        let field=web.textFields.firstMatch
        XCTAssertTrue(field.wait(for:\.isHittable,toEqual:true,timeout:25))
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout:2) {field.tap()}
        field.typeText(user)
        let proceed=web.buttons["Continue with email"].firstMatch
        if proceed.waitForExistence(timeout:2) {proceed.tap()} else {field.typeText("\n")}
        let secret=web.secureTextFields.firstMatch
        XCTAssertTrue(secret.wait(for:\.isHittable,toEqual:true,timeout:25))
        secret.tap()
        secret.typeText(password+"\n")
        // Success must return on its own without pressing Cancel or opening a link.
        XCTAssertTrue(web.waitForNonExistence(timeout:35))
        let decline=app.descendants(matching:.any).matching(identifier:"Save Password?").firstMatch.buttons["Not Now"].firstMatch
        if decline.waitForExistence(timeout:2) {decline.tap()}
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }
}

final class SignInHandoff:XCTestCase {
    let app=XCUIApplication()
    override func setUp() {
        continueAfterFailure=false
        app.launch()
    }

    func testConfirmBeforeCopyAndReturnToOriginal() throws {
        let local=app.buttons["Open on-device drafts"].firstMatch
        if local.waitForExistence(timeout:2) {local.tap()}
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2){back.tap()}
        app.buttons["New note"].firstMatch.tap()
        if back.waitForExistence(timeout:2){back.tap()}
        let text=app.textViews["Note text"]
        XCTAssertTrue(text.waitForExistence(timeout:6))
        let words="Study the reed beds on Friday"
        text.tap()
        text.typeText(words)
        if app.buttons["Done"].firstMatch.exists {app.buttons["Done"].firstMatch.tap()}
        let signIn=app.buttons["Sign in"].firstMatch
        let copy=app.buttons["Copy draft and continue"].firstMatch
        XCTAssertTrue(signIn.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertFalse(copy.exists)
        let hosted=HostedAccountTest(app:app)
        try hosted.open()
        XCTAssertTrue(copy.waitForExistence(timeout:15))
        XCTAssertTrue(app.buttons["Continue without copying"].exists)
        app.buttons["Close"].tap()
        XCTAssertTrue(signIn.waitForExistence(timeout:6))
        XCTAssertEqual(text.value as? String,words)
        try hosted.open()
        XCTAssertTrue(copy.waitForExistence(timeout:12))
        copy.tap()
        let save=app.buttons["Save to workspace"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout:12))
        XCTAssertEqual(text.value as? String,words)
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(save.waitForExistence(timeout:9))
        XCTAssertEqual(text.value as? String,words)
        XCTAssertFalse(signIn.exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.buttons["Account & devices"].firstMatch.tap()
        let out=app.buttons["Sign out"].firstMatch
        XCTAssertTrue(out.waitForExistence(timeout:8))
        out.tap()
        app.buttons["Sign out here"].firstMatch.tap()
        XCTAssertTrue(local.waitForExistence(timeout:9))
        local.tap()
        app.openPreviousNoteIfListed()
        XCTAssertTrue(signIn.waitForExistence(timeout:7))
        XCTAssertEqual(text.value as? String,words)
        try hosted.open(second:true)
        XCTAssertTrue(app.staticTexts["A different account"].waitForExistence(timeout:12))
        XCTAssertTrue(app.buttons["Use another account"].exists)
        XCTAssertTrue(copy.exists)
        app.buttons["Close"].tap()
        XCTAssertTrue(signIn.waitForExistence(timeout:6))
        XCTAssertEqual(text.value as? String,words)
    }
}
#endif
