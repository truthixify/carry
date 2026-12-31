#if targetEnvironment(simulator)
import XCTest

// Dedicated guest simulators only. Use the invented two-page River chart.pdf
// in local Files, or reopen the same pinned fixture from the study check.
final class StudyExportTests:XCTestCase {
    private let app=XCUIApplication()
    private var pad:Bool {UIDevice.current.userInterfaceIdiom == .pad}

    private func tap(_ label:String,file:StaticString=#filePath,line:UInt=#line) {
        let button=app.buttons[label].firstMatch
        XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:8),"Cannot reach "+label,file:file,line:line)
        button.tap()
    }

    private func openFixture() {
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2) {guest.tap()}
        app.openPreviousNoteIfListed()
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2) {back.tap()}
        XCTAssertFalse(app.buttons["Account & devices"].firstMatch.exists)
        let pages=app.buttons["PDF pages"].firstMatch
        if !app.buttons["Choose a reference"].firstMatch.waitForExistence(timeout:2) {
            if pad {tap("Study beside note")}
            else {tap("Note options");tap("Reference")}
        }
        if !pages.waitForExistence(timeout:3) {
            tap("Open PDF from Files")
            let chart=app.cells.matching(NSPredicate(format:"label BEGINSWITH %@ OR identifier BEGINSWITH %@","River chart","River chart")).firstMatch
            let local=pad ? "On My iPad":"On My iPhone"
            let folder=app.cells.matching(NSPredicate(format:"label == %@ OR identifier == %@",local,local)).firstMatch
            let browse=app.buttons["Browse"].firstMatch
            if !chart.waitForExistence(timeout:3) {
                // A file placed locally may not appear in Recents. Navigate
                // explicitly rather than opening an unrelated recent item.
                if !folder.exists,browse.waitForExistence(timeout:3),browse.isHittable {browse.tap()}
                if folder.waitForExistence(timeout:3),folder.isHittable {folder.tap()}
            }
            guard chart.wait(for:\.isHittable,toEqual:true,timeout:8) else {
                return XCTFail("Fixture unavailable. Browse \(browse.exists), local location \(folder.exists), local header \(app.navigationBars[local].firstMatch.exists), Recents \(app.navigationBars["Recents"].firstMatch.exists), files \(app.cells.count).")
            }
            chart.tap()
            let open=app.buttons["Open"].firstMatch
            if open.waitForExistence(timeout:2),open.isEnabled {open.tap()}
        }
        XCTAssertTrue(pages.waitForExistence(timeout:8))
        if pages.value as? String=="Page 1 of 2" {tap("Next PDF page")}
        let atSecondPage=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","Page 2 of 2"),object:pages)
        XCTAssertEqual(XCTWaiter.wait(for:[atSecondPage],timeout:8),.completed)
        let note=app.buttons["Chart at noon"].firstMatch
        if !note.exists {
            // Never replace an existing margin note.
            tap("PDF tools");tap("Page note")
            let field=app.alerts.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout:5))
            XCTAssertTrue(["","Write a margin note"].contains((field.value as? String) ?? ""))
            field.tap()
            field.typeText("Chart at noon")
            tap("Keep note")
        }
        XCTAssertTrue(note.waitForExistence(timeout:5))
    }

    func testRestoreReferenceControlsWithoutChangingTheDraft() {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let drawer=app.buttons["inspector.close"].firstMatch
        let unlock=app.buttons["Open on-device drafts"].firstMatch
        if unlock.waitForExistence(timeout:2) {unlock.tap()}
        app.openPreviousNoteIfListed()
        if pad,drawer.waitForExistence(timeout:2) {drawer.tap()}
        let editor=app.textViews["Note text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout:8))
        let original=editor.value as? String
        XCTAssertNotNil(original)
        openFixture()
        let marker=app.buttons["Highlighter"].firstMatch
        let thumbnail=app.buttons["Go to PDF page 2"].firstMatch
        tap("Highlighter")
        XCTAssertTrue(marker.wait(for:\.isSelected,toEqual:true,timeout:4))
        if !thumbnail.exists {tap("PDF pages")}
        XCTAssertTrue(thumbnail.waitForExistence(timeout:5))
        if pad {
            XCTAssertNotNil(original)
            tap("Note options")
            tap("Note inspector")
            XCTAssertTrue(drawer.waitForExistence(timeout:8))
            XCTAssertTrue(app.buttons["inspector.citation"].firstMatch.waitForExistence(timeout:6))
            XCTAssertEqual(editor.value as? String,original)
        }
        app.terminate()
        app.launchResumingNote()
        if pad {
            XCTAssertTrue(drawer.waitForExistence(timeout:10))
            XCTAssertFalse(app.buttons["PDF pages"].firstMatch.exists)
            XCTAssertEqual(editor.value as? String,original)
            app.typeKey(.leftArrow,modifierFlags:[])
            app.typeKey("j",modifierFlags:[.option,.command])
            XCTAssertTrue(drawer.waitForNonExistence(timeout:7))
        } else {
            tap("Note options")
            tap("Reference")
        }
        XCTAssertTrue(marker.wait(for:\.isSelected,toEqual:true,timeout:7))
        XCTAssertTrue(thumbnail.waitForExistence(timeout:8))
        let pages=app.buttons["PDF pages"].firstMatch
        XCTAssertEqual(pages.value as? String,"Page 2 of 2")
        tap("PDF pages")
        tap("Scroll")
        if pad {
            app.typeKey("j",modifierFlags:[.option,.command])
            XCTAssertTrue(drawer.waitForExistence(timeout:7))
            tap("inspector.citation")
            XCTAssertTrue(app.staticTexts["Cited area"].firstMatch.waitForExistence(timeout:8))
            XCTAssertTrue(editor.isHittable)
            XCTAssertEqual(editor.value as? String,original)
            tap("Dismiss citation highlight")
        } else {
            tap("Close")
        }
        XCTAssertTrue(editor.waitForExistence(timeout:5))
        XCTAssertEqual(editor.value as? String,original)
        XCTAssertFalse(app.buttons["Account & devices"].exists)
    }

    func testReviewOriginalCancelAndSaveMarkedCopyToLocalFiles() {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        openFixture()
        tap("PDF tools");tap("Save original PDF")
        let name=app.staticTexts["study.export.name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout:10))
        XCTAssertEqual(name.label,"River chart.pdf")
        XCTAssertTrue(app.staticTexts["The original PDF excludes all Carry marks and margin notes."].firstMatch.exists)
        XCTAssertFalse(app.buttons["Save"].firstMatch.exists)
        tap("Cancel")
        XCTAssertTrue(name.waitForNonExistence(timeout:6))
        XCTAssertTrue(app.buttons["Chart at noon"].firstMatch.exists)
        tap("PDF tools");tap("Save marked PDF")
        XCTAssertTrue(name.waitForExistence(timeout:10))
        XCTAssertEqual(name.label,"Marked River chart.pdf")
        XCTAssertTrue(app.staticTexts["This copy includes ink, highlights and margin notes from every page."].firstMatch.exists)
        XCTAssertFalse(app.buttons["Save"].firstMatch.exists)
        tap("Save to Files")
        let save=app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout:10))
        let local=pad ? "On My iPad":"On My iPhone"
        let location=app.descendants(matching:.any).matching(NSPredicate(format:"label == %@ OR identifier == %@",local,local)).firstMatch
        XCTAssertTrue(location.waitForExistence(timeout:8))
        if !app.navigationBars[local].firstMatch.exists && location.isHittable {location.tap()}
        XCTAssertTrue(save.wait(for:\.isHittable,toEqual:true,timeout:8))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout:10))
        XCTAssertTrue(app.staticTexts["Copy saved to Files."].firstMatch.waitForExistence(timeout:10))
        XCTAssertEqual(app.buttons["PDF pages"].firstMatch.value as? String,"Page 2 of 2")
        XCTAssertTrue(app.buttons["Chart at noon"].firstMatch.exists)
        if !pad {tap("Close reference")}
    }
}
#endif
