#if targetEnvironment(simulator) && CARRY_RECOVERY
import XCTest

// The local service's invented survey has the same row in two positions.
// The main app and the hosted sign-in build receive no sample commands.
extension HandoffTests {
    private var fieldGoal:String {"Check the West response count"}
    private func fieldText(_ text:String,timeout:Double=8)->XCUIElement {
        let element=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch
        if !element.waitForExistence(timeout:timeout) {return sharingElement(element)}
        return element
    }
    private func fieldButton(_ text:String) {
        let button=app.buttons[text].firstMatch
        if !button.waitForExistence(timeout:5) || !button.isHittable {_=sharingElement(button)}
        XCTAssertTrue(button.wait(for:\.isEnabled,toEqual:true,timeout:12))
        button.tap()
    }
    private func fieldUp(_ label:String) {
        let control=app.buttons[label].firstMatch
        for _ in 0..<5 {
            if control.waitForExistence(timeout:1) && control.isHittable {break}
            app.swipeDown(velocity:.slow)
        }
        XCTAssertTrue(control.wait(for:\.isHittable,toEqual:true,timeout:8))
        control.tap()
    }
    func chooseComparisonColumn(_ name:String) {
        fieldButton("Comparison key")
        // A picker popover can still be positioning itself on a compact
        // phone. Do not scroll its underlying form during this transition.
        let option=app.buttons[name].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout:12))
        XCTAssertTrue(option.wait(for:\.isHittable,toEqual:true,timeout:14))
        XCTAssertTrue(option.isEnabled)
        XCTAssertFalse(app.frame.intersection(option.frame).isEmpty)
        option.tap()
        XCTAssertTrue(option.waitForNonExistence(timeout:10))
        // Dismissing the menu and publishing the selected value are
        // separate updates when SwiftUI inserts the results section.
        let key=app.buttons["Comparison key"].firstMatch
        let selected=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",name),object:key)
        XCTAssertEqual(XCTWaiter.wait(for:[selected],timeout:8),.completed)
        XCTAssertEqual(key.value as? String,name)
    }
    private func fieldChanges() {
        fieldButton("Compare revisions")
        chooseComparisonColumn("Place")
        XCTAssertTrue(fieldText("West · Responses").exists)
        XCTAssertTrue(fieldText("Differences · 1").exists)
    }
    private func fieldSession() {
        waitForText(first)
        navigationMenu("Work sessions")
        let refresh=app.buttons["Refresh sessions"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout:12))
        if refresh.isHittable && refresh.isEnabled {refresh.tap()}
        fieldButton("Session "+fieldGoal)
    }
    func testAuthorizeFieldPreparation()throws {
        try signIn()
        waitForText(first)
        navigationMenu("Work sessions")
        let allowed=app.buttons["New session"].firstMatch
        if !allowed.waitForExistence(timeout:3) {fieldButton("Enable scheduling")}
        XCTAssertTrue(allowed.waitForExistence(timeout:12))
        fieldButton("Close")
        openFilesAndSources()
        fieldButton("Box sources")
        if !app.buttons["Inspect source"].firstMatch.waitForExistence(timeout:2) {
            fieldButton("Box account")
            fieldButton("Field course · Box sample")
            XCTAssertTrue(fieldText("Responses.csv").exists)
            XCTAssertTrue(fieldText("Revision 101").exists)
            XCTAssertFalse(app.buttons["Import sample file"].firstMatch.isEnabled)
            let purpose=sharingElement(app.textFields["Box purpose"].firstMatch)
            purpose.tap()
            purpose.typeText("Verify responses")
            fieldButton("Import sample file")
        }
        XCTAssertTrue(fieldText("Imported revision 101").exists)
        XCTAssertTrue(fieldText("No exports").exists)
        XCTAssertFalse(app.buttons["Export a copy"].exists)
        app.terminate()
    }
    func testRequestFieldPreparation() {
        waitForText(first)
        openFilesAndSources()
        fieldButton("Open file Responses.csv")
        fieldButton("Prepare a session")
        let goal=sharingElement(app.descendants(matching:.any).matching(identifier:"Session goal").firstMatch)
        goal.tap()
        goal.typeText(fieldGoal)
        // This isolated worker's hour of access started before the form
        // opened. Its default one-hour delay must not create an earlier job.
        let later=app.switches["Prepare later"].firstMatch
        func toggleLater() {
            app.revealRow(later)
            later.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
                .withOffset(CGVector(dx:-25,dy:0)).tap()
        }
        toggleLater()
        XCTAssertTrue(fieldText("Choose a time within 30 days").exists)
        let schedule=app.buttons["Schedule preparation"].firstMatch
        XCTAssertTrue(schedule.waitForExistence(timeout:5))
        XCTAssertFalse(schedule.isEnabled)
        toggleLater()
        fieldButton("Request preparation")
        XCTAssertTrue(fieldText("Waiting for a worker").exists)
        app.terminate()
    }
    func testCheckStaleFieldPlan() {
        fieldSession()
        XCTAssertTrue(fieldText("No labelled deadline found").exists)
        XCTAssertFalse(app.descendants(matching:.any)["session.checkedBox"].exists)
        fieldButton("Keep plan")
        let stale=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'file changed after preparation'")).firstMatch
        if !stale.waitForExistence(timeout:10) {fieldUp("All sessions");fieldButton("Session "+fieldGoal)}
        XCTAssertTrue(stale.waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["Return to review"].exists)
        XCTAssertFalse(app.buttons["Keep plan"].exists)
        fieldButton("Refresh Box source")
        XCTAssertTrue(fieldText("Current revision · v102").exists)
        app.terminate()
    }
    func testLinkRevisedFieldPassage() {
        fieldSession()
        fieldChanges()
        fieldButton("Open current passage")
        XCTAssertTrue(fieldText("Row 3").label.contains("v102"))
        let input=sharingElement(app.textFields["New task"].firstMatch)
        input.tap()
        // Finish the single-line title before scrolling the form. On a
        // compact phone, a swipe can otherwise land on the keyboard.
        input.typeText("Confirm West total\n")
        XCTAssertEqual(input.value as? String,"Confirm West total")
        let link=app.buttons["Link task to passage"].firstMatch
        app.revealRow(link)
        XCTAssertTrue(link.wait(for:\.isEnabled,toEqual:true,timeout:12))
        link.tap()
        XCTAssertTrue(fieldText("Task linked to passage.").exists)
        app.terminate()
    }
    func testInspectEarlierFieldPassage() {
        waitForText(first)
        openFilesAndSources()
        fieldButton("Box sources")
        fieldButton("Inspect source")
        fieldChanges()
        fieldButton("Open selected passage")
        XCTAssertTrue(fieldText("Row 2").label.contains("v101"))
        XCTAssertTrue(fieldText("West · 40 · Yes").exists)
        app.terminate()
    }
    func testReplaceFieldSession() {
        fieldSession()
        fieldButton("Review new request")
        let goal=app.descendants(matching:.any).matching(identifier:"Session goal").firstMatch
        XCTAssertTrue(goal.waitForExistence(timeout:12))
        XCTAssertEqual(goal.value as? String,fieldGoal)
        XCTAssertTrue(fieldText("v102").exists)
        fieldButton("Request preparation")
        XCTAssertTrue(fieldText("Waiting for a worker").exists)
        app.terminate()
    }
    func testKeepRevisedFieldSession() {
        waitForText(first)
        navigationMenu("Review & alerts")
        fieldButton("Session "+fieldGoal)
        XCTAssertTrue(fieldText("No labelled deadline found").exists)
        XCTAssertTrue(fieldText("West · 38").exists)
        fieldButton("Keep plan")
        fieldUp("Return to review")
        XCTAssertTrue(fieldText("Returned to review.").exists)
        fieldButton("Keep plan")
        XCTAssertTrue(fieldText("Kept the session plan").exists)
        app.terminate()
    }
    func testReopenFieldSessionFromResults() {
        waitForText(first)
        navigationMenu("Review & alerts")
        fieldButton("Results")
        fieldButton("Session "+fieldGoal)
        XCTAssertTrue(fieldText("Kept the session plan").exists)
        fieldButton("Open source passage")
        XCTAssertTrue(fieldText("Row 3").label.contains("v102"))
        XCTAssertTrue(fieldText("West · 38").exists)
        app.terminate()
    }
}

extension HandoffTests {
    private func preparedFocus() {
        waitForText(first)
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey("t",modifierFlags:[.option,.command])
        XCTAssertTrue(app.navigationBars["Focus"].firstMatch.waitForExistence(timeout:12))
    }
    private func preparedPassage() {
        fieldButton("Open task passage")
        XCTAssertTrue(fieldText("Row 2").label.contains("v101"))
        XCTAssertTrue(fieldText("West · 40 · Yes").exists)
        let screen=app.navigationBars["Source passage"].firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout:8))
        screen.buttons.firstMatch.tap()
        XCTAssertTrue(screen.waitForNonExistence(timeout:6))
    }
    func testMakeTaskFromKeptSession()throws {
        try signIn()
        fieldSession()
        if !app.buttons["Return to review"].firstMatch.waitForExistence(timeout:2) {fieldButton("Keep plan")}
        XCTAssertTrue(fieldText("Kept the session plan").exists)
        if !app.buttons["Schedule task"].firstMatch.waitForExistence(timeout:2) {
            chooseTaskNote("Riverside notes")
            fieldButton("Add project task")
        }
        let schedule=app.buttons["Schedule task"].firstMatch
        app.revealRow(schedule)
        XCTAssertFalse(app.buttons["Add project task"].exists)
        XCTAssertFalse(app.buttons["Open in Focus"].exists)
        app.terminate()
    }
    func testScheduleKeptTaskAndOfferFocus()throws {
        try signIn()
        fieldSession()
        if !app.buttons["Open in Focus"].firstMatch.waitForExistence(timeout:2) {
            fieldButton("Schedule task")
            let title=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
            XCTAssertTrue(title.waitForExistence(timeout:10))
            XCTAssertEqual(title.value as? String,fieldGoal)
            fieldButton("Save")
            let confirm=app.buttons["Save changes"].firstMatch
            if confirm.waitForExistence(timeout:2){confirm.tap()}
            XCTAssertTrue(title.waitForNonExistence(timeout:10))
        }
        fieldButton("Open in Focus")
        let task=app.buttons["focus.task"].firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:8))
        XCTAssertTrue((task.value as? String)?.contains(fieldGoal)==true)
        preparedPassage()
        fieldButton("Use scheduled time · 35 min")
        fieldButton("Start focus")
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout:12))
        XCTAssertEqual(outcome.label,fieldGoal)
        let offer=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Offer to iPhone'"))
        app.revealRow(offer.firstMatch)
        XCTAssertEqual(offer.count,1)
        XCTAssertTrue(offer.firstMatch.wait(for:\.isEnabled,toEqual:true,timeout:12))
        offer.firstMatch.tap()
        let cancel=app.buttons["Cancel transfer"].firstMatch
        if !cancel.wait(for:\.isHittable,toEqual:true,timeout:4) {app.revealRow(cancel)}
        XCTAssertTrue(cancel.waitForExistence(timeout:15))
        XCTAssertTrue(cancel.wait(for:\.isEnabled,toEqual:true,timeout:15))
        app.terminate()
    }
    func testFinishKeptFocusWithOriginalPassage() {
        preparedFocus()
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout:16))
        XCTAssertEqual(outcome.label,fieldGoal)
        if !app.buttons["End session"].exists {
            fieldButton("Accept transfer")
            fieldButton("Take control")
            XCTAssertTrue(app.buttons["Accept transfer"].firstMatch.waitForNonExistence(timeout:16))
        }
        app.revealRow(app.buttons["Open task passage"].firstMatch,up:false)
        preparedPassage()
        fieldButton("End session")
        fieldButton("Finish session")
        XCTAssertTrue(app.buttons["Start focus"].firstMatch.waitForExistence(timeout:15))
        XCTAssertTrue(app.buttons["Sync now"].firstMatch.waitForNonExistence(timeout:18))
        XCTAssertFalse(outcome.exists)
        app.terminate()
    }
    func testReopenKeptTaskHistory() {
        preparedFocus()
        XCTAssertTrue(app.buttons["Start focus"].firstMatch.waitForExistence(timeout:20))
        XCTAssertFalse(app.staticTexts["Focus outcome"].firstMatch.exists)
        let history=app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",fieldGoal))
        app.revealRow(history.firstMatch)
        XCTAssertEqual(history.count,1)
        history.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Session history"].firstMatch.waitForExistence(timeout:8))
        preparedPassage()
        app.revealRow(app.buttons["Mark "+fieldGoal+" complete"].firstMatch)
        app.terminate()
    }
}
#endif
