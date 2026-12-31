#if targetEnvironment(simulator)
import XCTest

final class FocusCheckpointTests:XCTestCase {
    private let app=XCUIApplication()
    private func button(_ name:String)->XCUIElement {app.buttons[name].firstMatch}
    private func field(_ id:String)->XCUIElement {
        app.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    private func show(_ element:XCUIElement,fromTop:Bool=true,file:StaticString=#filePath,line:UInt=#line) {
        app.revealRow(element,up:fromTop,file:file,line:line)
    }
    private func open(_ key:String,_ panel:String) {
        app.launch()
        let guest=button("Open on-device drafts")
        if guest.waitForExistence(timeout:2){guest.tap()}
        app.openPreviousNoteIfListed()
        let back=button("Back to note")
        if back.waitForExistence(timeout:1){back.tap()}
        XCTAssertTrue(app.textViews["Note text"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(button("Account & devices").exists)
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey(key,modifierFlags:[.command,.option])
        XCTAssertTrue(app.navigationBars[panel].firstMatch.waitForExistence(timeout:6))
    }
    private func start()->String {
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        let active=button("Return to focus")
        if active.waitForExistence(timeout:2) {
            show(active);active.tap()
            XCTAssertTrue(outcome.waitForExistence(timeout:6))
            XCTAssertNotNil(outcome.label.range(of:"^Tide checkpoint [0-9A-F]{5}$",options:.regularExpression))
            return outcome.label
        }
        let name="Tide checkpoint "+String(UUID().uuidString.prefix(5))
        let add=button("New calendar entry")
        show(add,fromTop:false);add.tap()
        let title=field("Calendar title")
        XCTAssertTrue(title.waitForExistence(timeout:6))
        title.tap();title.typeText(name)
        button("Save").tap()
        let confirm=button("Save changes")
        if confirm.waitForExistence(timeout:2){confirm.tap()}
        XCTAssertTrue(title.waitForNonExistence(timeout:6))
        let options=button("Options for "+name)
        show(options);options.tap()
        let choose=button("Start focus in this task")
        show(choose);choose.tap()
        let start=button("Start focus")
        show(start);start.tap()
        XCTAssertTrue(outcome.waitForExistence(timeout:6))
        XCTAssertEqual(outcome.label,name)
        return name
    }
    private func enter(_ marker:String,in field:XCUIElement) {
        show(field)
        field.tap()
        if field.value as? String != marker {
            app.typeKey("a",modifierFlags:.command)
            field.typeText(marker)
        }
        XCTAssertEqual(field.value as? String,marker)
    }

    func testRelaunchUnsentDraftThenSaveAndFinishWithTaskOpen() {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        open("k","Calendar")
        let name=start()
        let progress=field("focus.progress"),next=field("focus.next")
        enter("First marker",in:progress)
        if button("focus.nextField").waitForExistence(timeout:1) {button("focus.nextField").tap()}
        enter("Measure again",in:next)
        if button("focus.done").waitForExistence(timeout:1) {button("focus.done").tap()}
        let draft=app.staticTexts["Draft on this device"].firstMatch
        show(draft)
        app.terminate()
        open("t","Focus")
        XCTAssertEqual(app.staticTexts["Focus outcome"].firstMatch.label,name)
        show(progress)
        XCTAssertEqual(progress.value as? String,"First marker")
        show(next)
        XCTAssertEqual(next.value as? String,"Measure again")
        show(draft)
        let save=button("Save checkpoint")
        show(save);save.tap()
        XCTAssertTrue(draft.waitForNonExistence(timeout:4))
        let saved=app.staticTexts["First marker"].firstMatch
        show(saved)
        let end=button("End session")
        show(end,fromTop:false);end.tap()
        let finish=button("Finish session")
        XCTAssertTrue(finish.waitForExistence(timeout:5));finish.tap()
        XCTAssertTrue(button("Start focus").waitForExistence(timeout:7))
        XCTAssertFalse(app.staticTexts["Focus outcome"].firstMatch.exists)
        button("Close").tap()
        app.typeKey("k",modifierFlags:[.command,.option])
        XCTAssertTrue(app.navigationBars["Calendar"].firstMatch.waitForExistence(timeout:6))
        show(button("Complete "+name))
        button("Close").tap()
    }
}
#endif
