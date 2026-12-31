#if CARRY_RECOVERY && targetEnvironment(simulator)
import XCTest

extension HandoffTests {
    private func checkStudyPage(_ expected:String="Page 2 of 2") {
        let page=app.buttons["PDF pages"].firstMatch
        let predicate=NSPredicate(format:"value == %@",expected)
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:predicate,object:page)],timeout:12),.completed)
    }
    func testLinkSelectedPDFPageToDraft() throws {
        try signIn()
        waitForText(first)
        let chooser=app.buttons["Choose a reference"].firstMatch
        if !chooser.exists {app.buttons["Study beside note"].firstMatch.tap()}
        XCTAssertTrue(chooser.waitForExistence(timeout:8))
        let pages=app.buttons["PDF pages"].firstMatch
        if !pages.waitForExistence(timeout:3) {
            let guide=app.buttons["Field guide.pdf"].firstMatch
            XCTAssertTrue(guide.wait(for:\.isHittable,toEqual:true,timeout:8))
            guide.tap()
        }
        XCTAssertTrue(pages.waitForExistence(timeout:15))
        let field=app.textFields["Find text in PDF"].firstMatch
        if !field.exists {app.buttons["Find"].firstMatch.tap()}
        XCTAssertTrue(field.wait(for:\.isHittable,toEqual:true,timeout:8))
        field.tap()
        field.typeText("Estuary")
        app.buttons["Find next"].firstMatch.tap()
        checkStudyPage()
        app.buttons["PDF tools"].firstMatch.tap()
        app.buttons["Page note"].firstMatch.tap()
        let caption=app.alerts.textFields.firstMatch
        XCTAssertTrue(caption.waitForExistence(timeout:6))
        if caption.value as? String != "Private bank label" {
            caption.tap()
            caption.typeText("Private bank label")
        }
        app.buttons["Keep note"].firstMatch.tap()
        let link=app.buttons["Link PDF page"].firstMatch
        XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:8))
        link.tap()
        let add=app.alerts.buttons["Add to draft"].firstMatch
        XCTAssertTrue(add.wait(for:\.isHittable,toEqual:true,timeout:8))
        let cancel=app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.wait(for:\.isHittable,toEqual:true,timeout:6))
        cancel.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout:6))
        XCTAssertFalse(app.buttons["Save to workspace"].firstMatch.exists)
        link.tap()
        XCTAssertTrue(add.wait(for:\.isHittable,toEqual:true,timeout:8))
        add.tap()
        XCTAssertTrue(link.waitForNonExistence(timeout:8))
        app.buttons["Close reference"].firstMatch.tap()
        save()
        waitForText(first)
    }

    func testOpenLinkedPDFInOtherWindow() throws {
        try signIn()
        waitForText(first)
        app.buttons["Edit document"].firstMatch.tap()
        sharingButton("Section 3 options")
        sharingButton("Open cited page")
        checkStudyPage()
        XCTAssertTrue(app.staticTexts["Cited area"].firstMatch.waitForExistence(timeout:5))
        XCTAssertFalse(app.staticTexts["Private bank label"].firstMatch.exists)
        let hide=app.buttons["Dismiss citation highlight"].firstMatch
        XCTAssertTrue(hide.wait(for:\.isHittable,toEqual:true,timeout:8))
        hide.tap()
        XCTAssertTrue(hide.waitForNonExistence(timeout:4))
        app.buttons["Close reference"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Back to note"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["Save to workspace"].firstMatch.exists)
    }
    func testReviewMovedPDFAndReturnToOriginalQuotation() throws {
        try signIn()
        let options=app.buttons["Section 3 options"].firstMatch
        if !options.waitForExistence(timeout:2) {
            waitForText(first)
            app.buttons["Edit document"].firstMatch.tap()
        }
        sharingButton("Section 3 options")
        sharingButton("Open cited page")
        checkStudyPage()
        let marker=app.staticTexts["Cited area"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout:8))
        let isPad=UIDevice.current.userInterfaceIdiom == .pad
        let caption=app.buttons["Private bank label"].firstMatch
        XCTAssertEqual(caption.exists,isPad)
        let same=app.staticTexts["The same passage is in the new PDF. The citation still opens the original."].firstMatch
        let review=app.buttons["Review version"].firstMatch
        XCTAssertTrue(review.wait(for:\.isHittable,toEqual:true,timeout:12))
        review.tap()
        XCTAssertTrue(same.waitForExistence(timeout:12))
        sharingButton("Cancel")
        XCTAssertTrue(same.waitForNonExistence(timeout:5))
        checkStudyPage()
        XCTAssertTrue(marker.waitForExistence(timeout:6))
        review.tap()
        XCTAssertTrue(same.waitForExistence(timeout:12))
        sharingButton(isPad ? "Open PDF and copy selected marks":"Open new PDF without copying")
        checkStudyPage("Page 3 of 3")
        XCTAssertTrue(app.staticTexts["Matching area"].firstMatch.waitForExistence(timeout:6))
        XCTAssertEqual(caption.exists,isPad)
        sharingButton("Back to cited PDF")
        checkStudyPage()
        XCTAssertTrue(marker.waitForExistence(timeout:6))
        XCTAssertEqual(caption.exists,isPad)
        app.buttons["Close reference"].firstMatch.tap()
        XCTAssertTrue(options.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Save to workspace"].firstMatch.exists)
    }
}
#endif
