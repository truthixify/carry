#if targetEnvironment(simulator)
import XCTest

// The dedicated device's Files folder contains the invented inventory from
// the development guide. No account, service, permission or reset is used.
final class LocalFileTests:XCTestCase {
    private let app=XCUIApplication()
    private let fixtureName="Carry Brook Shoreline"
    private func control(_ text:String)->XCUIElement {app.buttons[text].firstMatch}
    private func openCapture() {
        app.launch()
        let guest=control("Open on-device drafts")
        if guest.waitForExistence(timeout:2){guest.tap()}
        app.openPreviousNoteIfListed()
        let back=control("Back to note")
        if back.waitForExistence(timeout:2){back.tap()}
        XCTAssertTrue(app.textViews["Note text"].firstMatch.waitForExistence(timeout:12))
        XCTAssertFalse(control("Account & devices").exists)
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey("c",modifierFlags:[.command,.option])
        XCTAssertTrue(app.navigationBars["Capture"].firstMatch.waitForExistence(timeout:10))
    }
    private func choose() {
        control("Open a file").tap()
        let file=app.cells.matching(NSPredicate(format:"label BEGINSWITH %@ OR identifier BEGINSWITH %@",fixtureName,fixtureName)).firstMatch
        let local=app.frame.width>600 ? "On My iPad":"On My iPhone"
        let folder=app.cells.matching(NSPredicate(format:"label == %@ OR identifier == %@",local,local)).firstMatch
        let browse=control("Browse")
        if !file.waitForExistence(timeout:2) {
            if !folder.exists,browse.waitForExistence(timeout:3),browse.isHittable {browse.tap()}
            if folder.waitForExistence(timeout:3),folder.isHittable {folder.tap()}
        }
        app.revealRow(file)
        file.tap()
        let open=control("Open")
        if open.waitForExistence(timeout:2),open.isEnabled {open.tap()}
    }
    private func checkPreview() {
        XCTAssertTrue(app.navigationBars["Review file"].firstMatch.waitForExistence(timeout:12))
        XCTAssertTrue(app.staticTexts[fixtureName+".txt"].firstMatch.waitForExistence(timeout:10))
        let hint=app.descendants(matching:.any).matching(identifier:"capture.previewHint").firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout:10))
        let excerpt=app.staticTexts["capture.excerpt"].firstMatch
        app.revealRow(excerpt)
        XCTAssertTrue(excerpt.label.hasPrefix("Bank 12 at first light."))
        XCTAssertLessThanOrEqual(excerpt.label.count,240)
        XCTAssertFalse(control("Send to workspace").exists)
        XCTAssertFalse(control("Open in a new note").exists)
    }
    func testReviewLongOriginalAndReopenOnDevice(){
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        openCapture()
        let row=app.buttons.matching(NSPredicate(format:"label CONTAINS %@",fixtureName+".txt")).firstMatch
        if row.waitForExistence(timeout:2) {app.revealRow(row);row.tap()} else {choose()}
        checkPreview()
        let expand=control("capture.expand")
        app.revealRow(expand,up:false)
        expand.tap()
        XCTAssertTrue(expand.wait(for:\.label,toEqual:"Collapse preview",timeout:8))
        let excerpt=app.staticTexts["capture.excerpt"].firstMatch
        XCTAssertGreaterThan(excerpt.label.count,240)
        expand.tap()
        XCTAssertTrue(expand.wait(for:\.label,toEqual:"Expand preview",timeout:8))
        app.terminate()
        openCapture()
        app.revealRow(row)
        row.tap()
        checkPreview()
        control("Done").tap()
        control("Close").tap()
        XCTAssertTrue(app.textViews["Note text"].firstMatch.waitForExistence(timeout:8))
    }
}
#endif
