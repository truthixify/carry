#if CARRY_RECOVERY && targetEnvironment(simulator)
import XCTest

// Deliberately leaves two unsent versions of a single invented note in
// the isolated run. The service must still contain only the original.
extension HandoffTests {
    private func scene(with paragraph:String)->XCUIElement {
        app.windows.containing(NSPredicate(format:"identifier == %@ AND value == %@","Note text",paragraph)).firstMatch
    }
    private func showWindows(in scene:XCUIElement) {
        let menu=scene.buttons["Note options"].firstMatch
        XCTAssertTrue(menu.wait(for:\.isHittable,toEqual:true,timeout:8))
        menu.tap()
        sharingButton("Note windows")
    }

    func testSelectAcrossIndependentWindowsThenReopenTheClosedDraft() throws {
        try signIn()
        let a=" West waterfall",b=" East waterfall"
        let firstDraft=first+a,otherDraft=first+b
        let left=scene(with:firstDraft),right=scene(with:otherDraft)
        // If interrupted between window operations, use the two saved
        // drafts from this isolated run. Never create a third window.
        if right.exists && (!left.exists || !left.textViews["Note text"].firstMatch.isHittable) {
            showWindows(in:right)
            sharingButton("Compare drafts")
            sharingButton("View other window")
        }
        if !left.waitForExistence(timeout:3) {
            waitForText(first)
            editor.coordinate(withNormalizedOffset:CGVector(dx:0.96,dy:0.75)).tap()
            editor.typeText(a)
            waitForText(firstDraft)
        }
        let primary=left.textViews["Note text"].firstMatch
        XCTAssertTrue(primary.wait(for:\.isHittable,toEqual:true,timeout:8))
        // Select the first word with a touch. This is independent of the
        // software keyboard's current hardware-modifier state.
        primary.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:14,dy:11)).doubleTap()
        showWindows(in:left)
        let existing=app.buttons["View competing draft"].firstMatch
        let saved=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Window '")).firstMatch
        if existing.exists {existing.tap()}
        else if saved.exists {saved.tap()}
        else {
            let create=app.buttons["Open saved version in new window"].firstMatch
            XCTAssertTrue(create.wait(for:\.isHittable,toEqual:true,timeout:8),
                          "The iPad needs windowed apps to open another scene.")
            create.tap()
        }
        if !right.waitForExistence(timeout:3) {
            let secondEditor=scene(with:first).textViews["Note text"].firstMatch
            XCTAssertTrue(secondEditor.wait(for:\.isHittable,toEqual:true,timeout:12))
            secondEditor.coordinate(withNormalizedOffset:CGVector(dx:0.96,dy:0.75)).tap()
            secondEditor.typeText(b)
        }
        XCTAssertTrue(right.waitForExistence(timeout:8))
        let compare=right.buttons["Another window has an unsaved version. Compare drafts."].firstMatch
        XCTAssertTrue(compare.wait(for:\.isHittable,toEqual:true,timeout:8))
        compare.tap()
        XCTAssertTrue(app.staticTexts[otherDraft].firstMatch.waitForExistence(timeout:6))
        XCTAssertTrue(app.staticTexts[firstDraft].firstMatch.waitForExistence(timeout:6))
        sharingButton("Select the same words here")
        XCTAssertTrue(app.navigationBars["Compare drafts"].firstMatch.waitForNonExistence(timeout:8))
        app.typeText("Our")
        let edited="Our"+String(first.dropFirst(3))+b
        let current=scene(with:edited)
        XCTAssertTrue(current.waitForExistence(timeout:8))
        showWindows(in:current)
        sharingButton("Close this window")
        XCTAssertTrue(current.waitForNonExistence(timeout:8))
        XCTAssertTrue(left.textViews["Note text"].firstMatch.wait(for:\.isHittable,toEqual:true,timeout:8))
        showWindows(in:left)
        sharingButton("Compare drafts")
        XCTAssertTrue(app.staticTexts[firstDraft].firstMatch.waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts[edited].firstMatch.waitForExistence(timeout:8))
        sharingButton("View other window")
        XCTAssertTrue(scene(with:edited).textViews["Note text"].firstMatch.wait(for:\.isHittable,toEqual:true,timeout:12))
        showWindows(in:scene(with:edited))
        sharingButton("Close this window")
        XCTAssertTrue(left.textViews["Note text"].firstMatch.wait(for:\.isHittable,toEqual:true,timeout:8))
    }
}
#endif
