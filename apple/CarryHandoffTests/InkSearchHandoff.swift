#if CARRY_RECOVERY && targetEnvironment(simulator)
import XCTest

extension HandoffTests {
    func testRecognizeAnotherNotebookAndLinkCorrection() throws {
        try signIn()
        // Reopen the seeded entry when resuming from an unfinished search.
        if editor.waitForExistence(timeout:4),editor.value as? String != first {
            let original=app.buttons["Open note Riverside notes"].firstMatch
            browseAllNotes()
            XCTAssertTrue(original.wait(for:\.isHittable,toEqual:true,timeout:5))
            original.tap()
        }
        waitForText(first)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        app.buttons["New note"].firstMatch.tap()
        expectStrokes(0)
        let options=app.buttons["Paper and options"].firstMatch
        options.tap()
        app.buttons["Find handwriting"].firstMatch.tap()
        let start=app.buttons["Read handwriting on this device"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout:8))
        XCTAssertFalse(start.isEnabled)
        let project=app.segmentedControls.buttons["This project"].firstMatch
        XCTAssertTrue(project.wait(for:\.isHittable,toEqual:true,timeout:8))
        project.tap()
        XCTAssertTrue(app.staticTexts["Watershed"].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(start.wait(for:\.isEnabled,toEqual:true,timeout:5))
        XCTAssertFalse(app.buttons["handwriting.reading"].firstMatch.exists)
        start.tap()
        let reading=app.buttons["handwriting.reading"].firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout:24))
        XCTAssertTrue(reading.label.localizedStandardContains("RIVER"))
        XCTAssertTrue(reading.label.contains("Riverside notes"))
        sharingElement(reading).tap()
        let field=app.descendants(matching:.any).matching(identifier:"handwriting.correction").firstMatch
        XCTAssertTrue(field.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertEqual((field.value as? String)?.uppercased(),"RIVER")
        field.coordinate(withNormalizedOffset:CGVector(dx:0.89,dy:0.5)).tap()
        field.typeText(" bank")
        XCTAssertEqual((field.value as? String)?.uppercased(),"RIVER BANK")
        sharingButton("Insert linked paragraph")
        expectStrokes(10)
        let highlight=app.buttons["Dismiss handwriting highlight"].firstMatch
        XCTAssertTrue(highlight.wait(for:\.isHittable,toEqual:true,timeout:6))
        highlight.tap()
        save()
        app.buttons["Back to note"].firstMatch.tap()
        waitForText(first)
        XCTAssertEqual(title.value as? String,"Riverside notes")
    }

    func testOpenCorrectedHandwritingFromParagraph() throws {
        try signIn()
        waitForText(first)
        app.buttons["Edit document"].firstMatch.tap()
        sharingButton("Section 2 options")
        sharingButton("Show original writing")
        expectStrokes(10)
        let highlight=app.buttons["Dismiss handwriting highlight"].firstMatch
        XCTAssertTrue(highlight.wait(for:\.isHittable,toEqual:true,timeout:6))
        highlight.tap()
        XCTAssertTrue(highlight.waitForNonExistence(timeout:5))
        app.terminate()
        app.launchResumingNote()
        expectStrokes(10)
        XCTAssertFalse(highlight.exists)
        XCTAssertFalse(app.buttons["Save to workspace"].firstMatch.exists)
    }
}
#endif
