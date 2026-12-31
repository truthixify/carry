#if targetEnvironment(simulator) && CARRY_RECOVERY
import XCTest

extension HandoffTests {
    private var findingSentence:String {"West reported 38 responses"}
    private var correctedSentence:String {"West reported 36 responses"}
    private func expectFinding(_ words:String) {
        let paragraph=documentParagraphs.matching(NSPredicate(format:"value == %@",words)).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout:12))
    }
    func testCiteReorderedValueInDraft()throws {
        try signIn()
        waitForText(first)
        navigationMenu("Files & sources")
        sharingButton("Open file Field counts.csv")
        sharingButton("Compare revisions")
        chooseComparisonColumn("Place")
        sharingButton("Cite current value")
        XCTAssertTrue(app.staticTexts["Selected value · 38"].firstMatch.waitForExistence(timeout:12))
        let field=sharingElement(app.descendants(matching:.any).matching(identifier:"finding.words").firstMatch)
        field.tap()
        field.typeText(findingSentence)
        sharingButton("finding.add")
        expectFinding(findingSentence)
        XCTAssertTrue(app.buttons["Save to workspace"].firstMatch.isEnabled)
        app.terminate()
    }
    func testPhoneStillHasOnlyTheOriginalBeforeFindingSave()throws {
        try signIn()
        waitForText(first)
        waitForRevision(1,by:"iPhone")
        app.buttons["Edit document"].firstMatch.tap()
        expectFinding(first)
        XCTAssertFalse(documentParagraphs.matching(NSPredicate(format:"value == %@",findingSentence)).firstMatch.exists)
        XCTAssertFalse(app.buttons["Open cited revision 102"].exists)
        app.buttons["Back to note"].firstMatch.tap()
        app.terminate()
    }
    func testPublishReviewedFindingAfterRestart() {
        expectFinding(findingSentence)
        app.buttons["Back to note"].firstMatch.tap()
        save()
        waitForRevision(2,by:"iPad")
        app.terminate()
    }
    func testPhoneRecitesOneChangedFinding() {
        waitForText(first)
        waitForRevision(2,by:"iPad")
        navigationMenu("Review & alerts")
        sharingButton("Decision Cited value changed")
        for value in ["As cited · 102 · 38","Current · 104 · 36"] {
            let reference=app.staticTexts[value].firstMatch
            XCTAssertTrue(reference.waitForExistence(timeout:6) || sharingElement(reference).exists)
        }
        sharingButton("Edit and re-cite")
        let field=sharingElement(app.descendants(matching:.any).matching(NSPredicate(format:"label == 'Replacement wording'")).firstMatch)
        XCTAssertEqual(field.value as? String,findingSentence)
        field.coordinate(withNormalizedOffset:CGVector(dx:0.98,dy:0.48)).tap()
        field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:findingSentence.count)+correctedSentence)
        XCTAssertEqual(field.value as? String,correctedSentence)
        sharingButton("Save and re-cite")
        let accepted=app.staticTexts["Edited and re-cited passage"].firstMatch
        XCTAssertTrue(accepted.waitForExistence(timeout:10) || sharingElement(accepted).exists)
        app.terminate()
    }
    func testReadCorrectedFindingAndExactRevision() {
        waitForText(first)
        waitForRevision(3,by:"iPhone")
        app.buttons["View full document"].firstMatch.tap()
        expectFinding(correctedSentence)
        sharingButton("Open cited revision 104")
        XCTAssertTrue(app.staticTexts["Yes · West · 36"].firstMatch.waitForExistence(timeout:12))
        XCTAssertFalse(app.staticTexts["Yes · West · 38"].exists)
        app.terminate()
    }
}
#endif
