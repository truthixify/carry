#if targetEnvironment(simulator)
import XCTest

// Use one fresh test identity. Run testCreateOnPhone before the tablet stage.
// The app supplies all calendar and timer state through the regular service.
extension HandoffTests {
    private var survey:String {"West bank count"}
    private var checkpoint:String {"Counted markers"}
    private var action:String {"Check scale"}
    private var finishedReading:String {"Scale confirmed"}
    private func control(_ name:String)->XCUIElement {app.buttons[name].firstMatch}
    private func formItem(_ id:String)->XCUIElement {
        app.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    private func openPanel(_ key:String,_ title:String) {
        XCTAssertTrue(editor.waitForExistence(timeout:8))
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey(key,modifierFlags:[.option,.command])
        XCTAssertTrue(app.navigationBars[title].firstMatch.waitForExistence(timeout:7))
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }
    private func reach(_ element:XCUIElement,up:Bool=true,file:StaticString=#filePath,line:UInt=#line) {
        app.revealRow(element,up:up,file:file,line:line)
    }
    private func press(_ button:XCUIElement,up:Bool=true,file:StaticString=#filePath,line:UInt=#line) {
        reach(button,up:up,file:file,line:line)
        XCTAssertTrue(button.wait(for:\.isEnabled,toEqual:true,timeout:16),file:file,line:line)
        button.tap()
    }
    private func setCheckpoint(_ words:String,next:String?=nil) {
        let progress=formItem("focus.progress")
        reach(progress,up:next != nil);progress.tap()
        app.typeKey("a",modifierFlags:.command);progress.typeText(words)
        XCTAssertEqual(progress.value as? String,words)
        if let next {
            if control("focus.nextField").waitForExistence(timeout:1){control("focus.nextField").tap()}
            let field=formItem("focus.next")
            reach(field);field.tap()
            field.typeText(next)
            XCTAssertEqual(field.value as? String,next)
        }
        if control("focus.done").waitForExistence(timeout:1){control("focus.done").tap()}
    }

    func testCreateCheckpointAndOfferOnTablet() throws {
        try testAppendOnTablet()
        waitForRevision(2,by:"iPad")
        openPanel("k","Calendar")
        press(control("New calendar entry"))
        let name=formItem("Calendar title")
        XCTAssertTrue(name.waitForExistence(timeout:6))
        name.tap();name.typeText(survey)
        press(control("Save"))
        let confirm=control("Save changes")
        if confirm.waitForExistence(timeout:2){confirm.tap()}
        XCTAssertTrue(name.waitForNonExistence(timeout:6))
        press(control("Options for "+survey))
        press(control("Start focus in this task"))
        press(control("Start focus"))
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout:8))
        XCTAssertEqual(outcome.label,survey)
        setCheckpoint(checkpoint,next:action)
        press(control("Save checkpoint"))
        let saved=app.staticTexts[checkpoint].firstMatch
        reach(saved)
        let offer=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Offer to iPhone'"))
        reach(offer.firstMatch)
        XCTAssertEqual(offer.count,1)
        press(offer.firstMatch)
        let cancel=control("Cancel transfer")
        XCTAssertTrue(cancel.waitForExistence(timeout:15))
        XCTAssertTrue(cancel.wait(for:\.isEnabled,toEqual:true,timeout:15))
        XCTAssertFalse(control("Accept transfer").exists)
        app.terminate()
    }

    func testReceiveCheckpointAndFinishOnPhone() {
        waitForText(first+second)
        waitForRevision(2,by:"iPad")
        openPanel("t","Focus")
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout:16))
        XCTAssertEqual(outcome.label,survey)
        XCTAssertFalse(control("End session").exists)
        reach(app.staticTexts[checkpoint].firstMatch)
        press(control("Accept transfer"))
        press(control("Take control"))
        let progress=formItem("focus.progress")
        XCTAssertTrue(control("Take control").waitForNonExistence(timeout:8))
        XCTAssertTrue(control("Accept transfer").waitForNonExistence(timeout:16))
        reach(progress,up:false)
        XCTAssertTrue(progress.wait(for:\.isEnabled,toEqual:true,timeout:16))
        XCTAssertEqual(progress.value as? String,checkpoint)
        XCTAssertEqual(formItem("focus.next").value as? String,action)
        setCheckpoint(finishedReading)
        press(control("End session"))
        press(control("Finish session"))
        XCTAssertTrue(control("Start focus").waitForExistence(timeout:10))
        XCTAssertTrue(control("Sync now").waitForNonExistence(timeout:18))
        XCTAssertFalse(outcome.exists)
        control("Close").tap()
        openPanel("k","Calendar")
        reach(control("Complete "+survey))
        control("Close").tap()
        app.terminate();app.launchResumingNote()
        testReturnAfterFocusAndLock()
    }

    func testReturnAfterFocusAndLock() {
        waitForText(first+second)
        waitForRevision(2,by:"iPad")
        XCTAssertFalse(app.webViews.firstMatch.exists)
        signOutAndLock()
    }

    func testReadFinishedCheckpointAndLockOnTablet() {
        waitForText(first+second)
        waitForRevision(2,by:"iPad")
        openPanel("t","Focus")
        XCTAssertTrue(control("Start focus").waitForExistence(timeout:20))
        XCTAssertFalse(app.staticTexts["Focus outcome"].firstMatch.exists)
        let history=app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",survey))
        reach(history.firstMatch)
        XCTAssertEqual(history.count,1)
        history.firstMatch.tap()
        let screen=app.navigationBars["Session history"].firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout:8))
        reach(app.staticTexts[finishedReading].firstMatch)
        reach(control("Mark "+survey+" complete"))
        // Only the earlier checkpoint has this wording, even after the phone
        // ended the session with a different final reading.
        reach(app.staticTexts[checkpoint].firstMatch)
        screen.buttons.firstMatch.tap()
        control("Close").tap()
        app.terminate();app.launchResumingNote()
        testReturnAfterFocusAndLock()
    }
}
#endif
