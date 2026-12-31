#if targetEnvironment(simulator)
import XCTest

final class WorkspaceKeysUITests:XCTestCase {
    private let app=XCUIApplication()
    private let option:XCUIElement.KeyModifierFlags=[.command,.option]
    private let shift:XCUIElement.KeyModifierFlags=[.command,.shift]
    private var editor:XCUIElement {app.textViews["Note text"].firstMatch}
    private var back:XCUIElement {app.buttons["Back to note"].firstMatch}

    private func ready() {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2){guest.tap()}
        app.openPreviousNoteIfListed()
        if back.waitForExistence(timeout:2){back.tap()}
        XCTAssertTrue(editor.waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["Account & devices"].firstMatch.exists)
        app.typeKey(.leftArrow,modifierFlags:[])
    }
    private func tap(_ label:String,file:StaticString=#filePath,line:UInt=#line) {
        let control=app.buttons[label].firstMatch
        XCTAssertTrue(control.wait(for:\.isHittable,toEqual:true,timeout:7),"Missing "+label,file:file,line:line)
        control.tap()
    }
    func testShortcutListCalendarAndConfirmedTimer() {
        ready()
        app.typeKey("/",modifierFlags:.command)
        let help=app.navigationBars["Keyboard shortcuts"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout:7))
        let calendarKey=app.descendants(matching:.any).matching(identifier:"shortcut.Calendar").firstMatch
        XCTAssertTrue(calendarKey.waitForExistence(timeout:5))
        XCTAssertTrue(calendarKey.label.contains("Option + Command + K"))
        tap("Close")
        XCTAssertTrue(help.waitForNonExistence(timeout:5))
        app.typeKey("k",modifierFlags:option)
        let calendar=app.navigationBars["Calendar"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout:7))
        let title="River survey keyboard"
        let entry=app.buttons["Options for "+title].firstMatch
        if !entry.waitForExistence(timeout:2) {
            tap("New calendar entry")
            let field=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout:5))
            field.tap();field.typeText(title)
            tap("Save")
            let confirm=app.buttons["Save changes"].firstMatch
            if confirm.waitForExistence(timeout:1) {confirm.tap()}
        }
        XCTAssertTrue(entry.waitForExistence(timeout:6))
        tap("Close")
        XCTAssertTrue(calendar.waitForNonExistence(timeout:5))
        app.typeKey("t",modifierFlags:option)
        XCTAssertTrue(app.navigationBars["Focus"].firstMatch.waitForExistence(timeout:7))
        let start=app.buttons["Start focus"].firstMatch
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        if !outcome.exists {
            XCTAssertTrue(start.waitForExistence(timeout:7))
            let task=app.descendants(matching:.any).matching(identifier:"focus.task").firstMatch
            XCTAssertTrue(task.waitForExistence(timeout:6))
            XCTAssertTrue((task.value as? String)?.hasPrefix(title)==true,"The current task must be the invented keyboard exercise.")
            XCTAssertFalse(outcome.exists)
            XCTAssertTrue(start.wait(for:\.isHittable,toEqual:true,timeout:6))
            XCTAssertTrue(start.isEnabled)
            app.typeKey("t",modifierFlags:shift)
        }
        XCTAssertTrue(outcome.waitForExistence(timeout:8))
        XCTAssertEqual(outcome.label,title)
        let end=app.buttons["End session"].firstMatch
        if !end.isHittable {app.swipeUp()}
        tap("End session")
        tap("Finish session")
        XCTAssertTrue(outcome.waitForNonExistence(timeout:8))
        tap("Close")
        XCTAssertTrue(editor.waitForExistence(timeout:6))
    }

    // Run after pinning the two-page River chart fixture. Exercise the same
    // commands with a full-screen reference and beside an editable draft.
    func testReturnFromReferenceAndInsertQuoteWithoutOpeningCalendar() {
        ready()
        app.typeKey("n",modifierFlags:.command)
        if back.waitForExistence(timeout:3) {back.tap()}
        XCTAssertTrue(editor.wait(for:\.isHittable,toEqual:true,timeout:7))
        let original="This bank"
        if (editor.value as? String) != original {
            XCTAssertEqual(editor.value as? String,"")
            editor.tap();editor.typeText(original)
        }
        app.typeKey("2",modifierFlags:option)
        let field=app.textFields["Find text in PDF"].firstMatch
        XCTAssertTrue(field.wait(for:\.isHittable,toEqual:true,timeout:10))
        app.typeText("South bend")
        tap("Find next")
        let insert=app.buttons["Insert citation"].firstMatch
        XCTAssertTrue(insert.waitForExistence(timeout:7))
        app.typeKey("k",modifierFlags:shift)
        XCTAssertTrue(insert.waitForNonExistence(timeout:8))
        XCTAssertFalse(app.navigationBars["Calendar"].exists)
        app.typeKey("1",modifierFlags:option)
        XCTAssertTrue(editor.wait(for:\.isHittable,toEqual:true,timeout:8))
        app.typeText(" is clear.")
        XCTAssertEqual(editor.value as? String,original+" is clear.")
        let all=app.buttons["View full document"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout:5))
        all.tap()
        let quote=app.textViews.matching(NSPredicate(format:"value CONTAINS %@ AND value CONTAINS %@","South bend","River chart.pdf")).firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout:8))
        XCTAssertTrue((quote.value as? String)?.contains("p. 2")==true)
        tap("Back to note")
    }
}
#endif
