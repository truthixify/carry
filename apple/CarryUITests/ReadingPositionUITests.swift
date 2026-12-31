#if targetEnvironment(simulator)
import XCTest

// Only use an invented guest note in the dedicated simulators. This test
// leaves its draft in place and never edits a previously selected note.
final class ReadingPositionUITests:XCTestCase {
    func testResumeReadingAwayFromTheCursorAfterRelaunch() throws {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2) {guest.tap()}
        app.openPreviousNoteIfListed()
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2) {back.tap()}
        let editor=app.textViews["Note text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout:7))
        XCTAssertFalse(app.buttons["Account & devices"].firstMatch.exists)
        app.buttons["New note"].firstMatch.tap()
        if back.waitForExistence(timeout:3) {back.tap()}
        XCTAssertTrue(editor.wait(for:\.isHittable,toEqual:true,timeout:8))
        let body=(1...110).map{String($0)}.joined(separator:"\n")
        XCTAssertTrue((editor.value as? String)?.isEmpty==true)
        editor.tap()
        editor.typeText(body)
        XCTAssertTrue((editor.value as? String)==body)
        let done=app.buttons["Done"].firstMatch
        XCTAssertTrue(done.wait(for:\.isHittable,toEqual:true,timeout:5))
        done.tap()

        // Scroll up from the last row, leaving the insertion point on 110.
        let start=editor.coordinate(withNormalizedOffset:CGVector(dx:0.4,dy:0.18))
        let end=editor.coordinate(withNormalizedOffset:CGVector(dx:0.4,dy:0.85))
        // On a full-height iPad, two long drags span the entire fixture.
        let drags=editor.frame.height>740 ? 1:2
        for _ in 0..<drags {
            start.press(forDuration:0.06,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.35)
        }
        // Opening the guide allows the scroll to settle. The note must
        // survive both losing focus and a fresh process.
        app.buttons["Note options"].firstMatch.tap()
        let keys=app.buttons["Keyboard shortcuts"].firstMatch
        XCTAssertTrue(keys.waitForExistence(timeout:5))
        keys.tap()
        XCTAssertTrue(app.navigationBars["Keyboard shortcuts"].firstMatch.waitForExistence(timeout:6))
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(editor.wait(for:\.isHittable,toEqual:true,timeout:9))
        XCTAssertTrue((editor.value as? String)==body)
        let visible=Int(editor.frame.height/20)
        editor.coordinate(withNormalizedOffset:CGVector(dx:0.35,dy:0.12)).tap()
        app.typeText("!")
        let changed=try XCTUnwrap(editor.value as? String)
        XCTAssertEqual(changed.replacingOccurrences(of:"!",with:""),body)
        let marker=try XCTUnwrap(changed.firstIndex(of:"!"))
        let row=changed[..<marker].filter{$0=="\n"}.count+1
        XCTAssertGreaterThan(row,max(4,visible/5))
        XCTAssertLessThan(row,110-visible)
        done.tap()
    }
}
#endif
