#if CARRY_RECOVERY && targetEnvironment(simulator)
import XCTest

extension HandoffTests {
    private var earlierText:String {"Low tide at dawn."}
    private var adjacentText:String {"West bank."}
    private var newEnding:String {" Reed beds."}

    private func paragraphs(_ expected:String,_ next:String,file:StaticString=#filePath,line:UInt=#line) {
        for (i,text) in [expected,next].enumerated() {
            let field=documentParagraphs.element(boundBy:i)
            let value=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",text),object:field)
            XCTAssertEqual(XCTWaiter.wait(for:[value],timeout:8),.completed,file:file,line:line)
        }
    }

    func testChooseEarlierParagraphWithUnsentNeighbor() throws {
        try signIn()
        waitForText(first)
        app.buttons["Edit document"].firstMatch.tap()
        let second=documentParagraphs.element(boundBy:1)
        XCTAssertTrue(second.waitForExistence(timeout:8))
        if second.value as? String == adjacentText {
            second.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.5)).tap()
            second.typeText(newEnding)
        }
        paragraphs(first,adjacentText+newEnding)
        app.buttons["History"].firstMatch.tap()
        sharingButton("Compare revision 1")
        sharingButton("history.paragraph.1")
        let apply=app.buttons["Apply to draft"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout:6),
                      "Earlier text visible: \(app.buttons["Use earlier text"].firstMatch.exists). History row visible: \(app.buttons["history.paragraph.1"].firstMatch.exists).")
        XCTAssertFalse(apply.isEnabled)
        app.buttons["Use earlier text"].firstMatch.tap()
        XCTAssertTrue(apply.wait(for:\.isEnabled,toEqual:true,timeout:5))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout:6))
        sharingButton("history.paragraph.1")
        XCTAssertTrue(apply.waitForExistence(timeout:6),
                      "Earlier text visible: \(app.buttons["Use earlier text"].firstMatch.exists). History row visible: \(app.buttons["history.paragraph.1"].firstMatch.exists).")
        XCTAssertFalse(apply.isEnabled)
        app.buttons["Use earlier text"].firstMatch.tap()
        apply.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout:6))
        paragraphs(earlierText,adjacentText+newEnding)
        app.buttons["Undo section edit"].firstMatch.tap()
        paragraphs(first,adjacentText+newEnding)
        app.buttons["Redo section edit"].firstMatch.tap()
        paragraphs(earlierText,adjacentText+newEnding)
        XCTAssertTrue(app.buttons["Save to workspace"].firstMatch.isEnabled)
        app.terminate()
    }

    func testOnlySavedParagraphsBeforePhoneSave() throws {
        try signIn()
        waitForText(first)
        app.buttons["Edit document"].firstMatch.tap()
        paragraphs(first,adjacentText)
        app.buttons["Back to note"].firstMatch.tap()
        waitForText(first)
    }

    func testSaveSelectedParagraphAfterRestart() {
        paragraphs(earlierText,adjacentText+newEnding)
        app.buttons["Back to note"].firstMatch.tap()
        waitForText(earlierText)
        save()
    }

    func testReadBothParagraphsAfterPhoneSave() {
        let refresh=app.buttons["Refresh"].firstMatch
        XCTAssertTrue(refresh.wait(for:\.isHittable,toEqual:true,timeout:8))
        refresh.tap()
        waitForText(earlierText)
        app.buttons["Edit document"].firstMatch.tap()
        paragraphs(earlierText,adjacentText+newEnding)
        XCTAssertFalse(app.buttons["Save to workspace"].firstMatch.exists)
    }
}
#endif
