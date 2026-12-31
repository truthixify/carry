import XCTest

final class CalendarTests:XCTestCase {
    let app=XCUIApplication()
    func openCalendar() {
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:1){back.tap()}
        let today=app.buttons["Today"].firstMatch
        if today.waitForExistence(timeout:1) {
            today.tap()
            let open=app.buttons["Today calendar"].firstMatch
            XCTAssertTrue(open.wait(for:\.isHittable,toEqual:true,timeout:6))
            open.tap()
        } else {
            let open=app.buttons["Calendar"].firstMatch
            if !open.wait(for:\.isHittable,toEqual:true,timeout:2) {
                let sidebar=app.buttons["Show Sidebar"].firstMatch
                if sidebar.exists {sidebar.tap()}
            }
            XCTAssertTrue(open.wait(for:\.isHittable,toEqual:true,timeout:6))
            open.tap()
        }
        XCTAssertTrue(app.navigationBars["Calendar"].waitForExistence(timeout:7))
    }
    private func visible(_ element:XCUIElement,up:Bool=true,file:StaticString=#filePath,line:UInt=#line) {
        if !element.wait(for:\.isHittable,toEqual:true,timeout:1.5) {
            for _ in 0..<3 where !element.exists || !element.isHittable {
                if up {app.swipeUp()} else {app.swipeDown()}
            }
        }
        if !element.exists || !element.isHittable {add(XCTAttachment(screenshot:app.screenshot()))}
        XCTAssertTrue(element.wait(for:\.isHittable,toEqual:true,timeout:3),file:file,line:line)
    }
    func testPlanDaySwitchViewsAndReopen() throws {
        continueAfterFailure=false
        app.launch()
        openCalendar()
        let add=app.buttons["New calendar entry"].firstMatch
        XCTAssertTrue(add.wait(for:\.isHittable,toEqual:true,timeout:5))
        add.tap()
        let title=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout:5))
        let name="Field study "+String(UUID().uuidString.prefix(5))
        title.tap()
        title.typeText(name)
        app.buttons["Save"].firstMatch.tap()
        let keep=app.buttons["Save changes"].firstMatch
        if keep.waitForExistence(timeout:1) {keep.tap()}
        let options=app.buttons["Options for "+name].firstMatch
        visible(options)
        for mode in ["Day","Week","Month","Agenda"] {
            let tab=app.segmentedControls.buttons[mode].firstMatch
            visible(tab,up:false)
            tab.tap()
            XCTAssertTrue(tab.isSelected)
            visible(options)
        }
        let done=app.buttons["Complete "+name].firstMatch
        visible(done)
        done.tap()
        let reopen=app.buttons["Reopen "+name].firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout:5))
        app.terminate()
        app.launch()
        openCalendar()
        visible(reopen)
        reopen.tap()
        XCTAssertTrue(done.waitForExistence(timeout:5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }
    func testStartPauseRelaunchFinishAndKeepTaskOpen() {
        continueAfterFailure=false
        app.launch()
        openCalendar()
        let name:String
        let active=app.buttons["Return to focus"].firstMatch
        let focus=app.buttons["Start focus"].firstMatch
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        if active.waitForExistence(timeout:2) {
            // A previous interrupted test may have already created the synthetic task.
            visible(active);active.tap()
            XCTAssertTrue(outcome.waitForExistence(timeout:5))
            name=outcome.label
            XCTAssertTrue(name.hasPrefix("Tide "))
        } else {
            let add=app.buttons["New calendar entry"].firstMatch
            visible(add,up:false)
            add.tap()
            let title=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
            XCTAssertTrue(title.waitForExistence(timeout:5))
            name="Tide "+String(UUID().uuidString.prefix(5))
            title.tap();title.typeText(name)
            app.buttons["Save"].firstMatch.tap()
            let keep=app.buttons["Save changes"].firstMatch
            if keep.waitForExistence(timeout:1) {keep.tap()}
            let options=app.buttons["Options for "+name].firstMatch
            visible(options);options.tap()
            let menu=app.buttons["Start focus in this task"].firstMatch
            visible(menu);menu.tap()
            XCTAssertTrue(app.navigationBars["Focus"].waitForExistence(timeout:5))
            visible(focus);focus.tap()
            XCTAssertTrue(outcome.waitForExistence(timeout:5))
            XCTAssertEqual(outcome.label,name)
        }
        let pause=app.buttons["Pause focused work"].firstMatch
        visible(pause,up:false);pause.tap()
        let resume=app.buttons["Resume focused work"].firstMatch
        visible(resume)
        app.terminate();app.launch()
        openCalendar()
        visible(active);active.tap()
        visible(resume);resume.tap()
        visible(pause)
        let end=app.buttons["End session"].firstMatch
        visible(end);end.tap()
        let finish=app.buttons["Finish session"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout:4));finish.tap()
        visible(focus,up:false)
        app.buttons["Close"].firstMatch.tap()
        openCalendar()
        visible(app.buttons["Complete "+name].firstMatch)
    }
}
