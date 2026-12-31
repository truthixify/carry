#if targetEnvironment(simulator)
import XCTest

// This creates a fresh local note and retains it for the persistence check.
final class PaperLabelTests:XCTestCase {
    func testResizeUndoAndPreviewAfterRestart() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        func press(_ id:String,file:StaticString=#filePath,line:UInt=#line) {
            let control=app.buttons[id].firstMatch
            XCTAssertTrue(control.wait(for:\.isHittable,toEqual:true,timeout:12),file:file,line:line)
            control.tap()
        }
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2) {guest.tap()}
        app.openPreviousNoteIfListed()
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2) {back.tap()}
        let editor=app.textViews["Note text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Account & devices"].firstMatch.exists)
        press("New note")
        let options=app.buttons["Paper and options"].firstMatch
        if !options.waitForExistence(timeout:2) {
            XCTAssertTrue((editor.value as? String)?.isEmpty==true)
            press("Write")
        }
        press("Paper and options")
        press("Add text to paper")
        let field=app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:8))
        field.tap()
        field.typeText("Reeds")
        app.alerts.buttons["Add text"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout:8))
        press("Back to note")
        press("Edit document")
        let words=app.descendants(matching:.any).matching(identifier:"paper.words").firstMatch
        app.revealRow(words)
        XCTAssertEqual(words.value as? String,"Reeds")
        let extra=" in the shallows. The first sample came from the east bank during low water. The second sample came from the west bank at noon."
        words.tap()
        words.typeText(extra)
        let done=app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout:2),done.isHittable {done.tap()}
        let body=words.value as? String
        XCTAssertTrue(body?.contains(extra)==true && body?.contains("Reeds")==true)
        let fit=app.buttons["paper.fit"].firstMatch
        app.revealRow(fit)
        fit.tap()
        XCTAssertTrue(fit.waitForNonExistence(timeout:8))
        press("Undo section edit")
        app.revealRow(fit)
        press("Redo section edit")
        XCTAssertTrue(fit.waitForNonExistence(timeout:8))
        app.terminate()
        app.launchResumingNote()
        app.revealRow(words)
        XCTAssertEqual(words.value as? String,body)
        XCTAssertFalse(fit.exists)
        press("Back to note")
        press("Write")
        press("Paper and options")
        press("Import & export")
        press("Export pages")
        XCTAssertFalse(app.buttons["Save to Files"].exists)
        press("Preview copy")
        XCTAssertTrue(app.buttons["Save to Files"].firstMatch.waitForExistence(timeout:15))
        press("Close")
        press("Back to note")
        XCTAssertTrue(editor.waitForExistence(timeout:10))
    }
}
#endif
