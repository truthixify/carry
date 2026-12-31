#if targetEnvironment(simulator)
import XCTest

final class CalendarOverlapTests:XCTestCase {
    private let app=XCUIApplication()
    private func control(_ name:String)->XCUIElement {app.buttons[name].firstMatch}
    private func tap(_ name:String,file:StaticString=#filePath,line:UInt=#line) {
        let button=control(name)
        XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:6),"Cannot reach "+name,file:file,line:line)
        button.tap()
    }
    private func open() {
        app.launch()
        let guest=control("Open on-device drafts")
        if guest.waitForExistence(timeout:2) {guest.tap()}
        app.openPreviousNoteIfListed()
        let back=control("Back to note")
        if back.waitForExistence(timeout:1) {back.tap()}
        XCTAssertTrue(app.textViews["Note text"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(control("Account & devices").exists)
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey("k",modifierFlags:[.command,.option])
        XCTAssertTrue(app.navigationBars["Calendar"].firstMatch.waitForExistence(timeout:6))
    }
    private func create(_ name:String) {
        tap("New calendar entry")
        let field=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.tap();field.typeText(name)
        tap("Save")
        let confirm=control("Save changes")
        if confirm.waitForExistence(timeout:2) {confirm.tap()}
        XCTAssertTrue(field.waitForNonExistence(timeout:7))
    }
    private func options(_ name:String) {
        let button=control("Options for "+name)
        for _ in 0..<6 where !button.exists || !button.isHittable {app.swipeUp()}
        tap("Options for "+name)
    }
    private func enable(_ element:XCUIElement) {
        if element.value as? String != "1" {
            // The accessibility element covers the whole row. Touch the
            // actual control at its trailing edge, away from the label.
            element.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
                .withOffset(CGVector(dx:-25,dy:0)).tap()
        }
        let selected=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:element)
        XCTAssertEqual(XCTWaiter.wait(for:[selected],timeout:4),.completed)
    }
    private func reveal(_ element:XCUIElement) {
        for _ in 0..<6 where !element.exists || !element.isHittable {app.swipeUp(velocity:.slow)}
        XCTAssertTrue(element.wait(for:\.isHittable,toEqual:true,timeout:5))
    }

    func testReviewOriginalTimeKeepsTheLaterReminder() throws {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        open()
        // Resume only a deliberately named synthetic entry from a previous
        // run. Without a supplied test identifier create a new pair.
        let prior=ProcessInfo.processInfo.environment["CARRY_OVERLAP_FIXTURE"]
        let code=prior ?? String(UUID().uuidString.prefix(5))
        XCTAssertNotNil(code.range(of:"^[A-F0-9]{5}$",options:.regularExpression))
        let name="Rain log "+code
        if prior==nil {
            create(name)
            create("Survey "+code)
            options(name)
            tap("Resolve overlap")
            XCTAssertTrue(control("calendar.opening.0").waitForExistence(timeout:6))
            app.typeKey("1",modifierFlags:.command)
            tap("Move this date")
            XCTAssertTrue(app.navigationBars["Resolve overlap"].firstMatch.waitForNonExistence(timeout:8))
        }
        options(name)
        if !control("Review original time").waitForExistence(timeout:2) {
            tap("Edit entry")
            let field=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout:6))
            XCTAssertTrue((field.value as? String)==name)
            let reminders=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Reminders'")).firstMatch
            reveal(reminders)
            reminders.tap()
            let lead=app.switches["30 minutes before"].firstMatch
            XCTAssertTrue(lead.waitForExistence(timeout:5))
            enable(lead)
            XCTAssertEqual(lead.value as? String,"1")
            app.navigationBars["Reminder times"].buttons.firstMatch.tap()
            tap("Save")
            tap("Save changes")
            XCTAssertTrue(field.waitForNonExistence(timeout:7))
            options(name)
        }
        tap("Review original time")
        let title=app.navigationBars["Review original time"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout:6))
        XCTAssertFalse(control("Restore time").isEnabled)
        let notice=app.staticTexts["You changed the reminders after this move. Your new settings will be kept."].firstMatch
        if !notice.waitForExistence(timeout:2) {
            // A historical decision made before reminder snapshots were
            // stored still has to show the current, start-based reminder.
            let anchored=app.staticTexts["Reminders move with the new start."].firstMatch
            reveal(anchored)
            XCTAssertNotNil(prior)
        }
        let allow=app.switches["Allow this overlap"].firstMatch
        for _ in 0..<4 where !allow.exists || !allow.isHittable {app.swipeDown(velocity:.slow)}
        XCTAssertTrue(allow.wait(for:\.isHittable,toEqual:true,timeout:5))
        enable(allow)
        XCTAssertTrue(control("Restore time").wait(for:\.isEnabled,toEqual:true,timeout:5))
        tap("Restore time")
        XCTAssertTrue(title.waitForNonExistence(timeout:8))
        app.terminate()
        open()
        options(name)
        XCTAssertTrue(control("Resolve overlap").waitForExistence(timeout:6))
        XCTAssertFalse(control("Review original time").exists)
        tap("Edit entry")
        let updated=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Reminders'")).firstMatch
        reveal(updated)
        updated.tap()
        let retained=app.switches["30 minutes before"].firstMatch
        XCTAssertTrue(retained.waitForExistence(timeout:6))
        XCTAssertEqual(retained.value as? String,"1")
        app.navigationBars["Reminder times"].buttons.firstMatch.tap()
        tap("Cancel")
    }

    func testCancelThenResolveByKeyboardAndReopen() {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        open()
        let code=String(UUID().uuidString.prefix(5))
        let name="Rain log "+code,other="Survey "+code
        create(name)
        create(other)
        let title=app.navigationBars["Resolve overlap"].firstMatch
        let choice=control("calendar.opening.0")
        func review() {
            options(name)
            tap("Resolve overlap")
            XCTAssertTrue(title.waitForExistence(timeout:7))
            XCTAssertTrue(app.staticTexts[other].firstMatch.waitForExistence(timeout:4))
            XCTAssertTrue(choice.waitForExistence(timeout:6))
            XCTAssertFalse(control("Move this date").isEnabled)
        }
        review()
        let first=choice.label
        XCTAssertFalse(first.isEmpty)
        app.typeKey("1",modifierFlags:.command)
        XCTAssertTrue(choice.wait(for:\.isSelected,toEqual:true,timeout:5))
        tap("Cancel")
        XCTAssertTrue(title.waitForNonExistence(timeout:7))
        review()
        XCTAssertEqual(choice.label,first)
        app.typeKey("1",modifierFlags:.command)
        XCTAssertTrue(choice.wait(for:\.isSelected,toEqual:true,timeout:5))
        tap("Move this date")
        XCTAssertTrue(title.waitForNonExistence(timeout:8))
        app.terminate()
        open()
        options(name)
        XCTAssertTrue(control("Edit entry").waitForExistence(timeout:6))
        XCTAssertFalse(control("Resolve overlap").exists)
        app.typeKey(.escape,modifierFlags:[])
    }
}
#endif
