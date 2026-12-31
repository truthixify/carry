#if targetEnvironment(simulator)
import XCTest

// Copy both invented Carry Brook files into On My iPhone / On My iPad first.
// Run in this order on the dedicated, signed-out simulators.
final class CalendarFileUITests:XCTestCase {
    private let app=XCUIApplication()
    private var pad:Bool {app.frame.width>600}
    private var entry:XCUIElement {
        app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'calendar.import.' AND label CONTAINS 'Brook seminar'")).firstMatch
    }
    private func button(_ name:String)->XCUIElement {app.buttons[name].firstMatch}
    private func tap(_ name:String,up:Bool=true,file:StaticString=#filePath,line:UInt=#line) {
        let control=button(name)
        app.revealRow(control,up:up,file:file,line:line)
        XCTAssertTrue(control.isEnabled,file:file,line:line)
        control.tap()
    }
    override func setUp() {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let local=button("Open on-device drafts")
        if local.waitForExistence(timeout:2) {local.tap()}
        app.openPreviousNoteIfListed()
        let back=button("Back to note")
        if back.waitForExistence(timeout:2) {back.tap()}
        XCTAssertTrue(app.textViews["Note text"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(button("Account & devices").exists)
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey("k",modifierFlags:[.command,.option])
        XCTAssertTrue(app.navigationBars["Calendar"].firstMatch.waitForExistence(timeout:6))
        tap("Calendar files")
        XCTAssertTrue(app.navigationBars["Calendar files"].firstMatch.waitForExistence(timeout:6))
    }
    private func choose(_ suffix:String) {
        tap("Choose a calendar file",up:false)
        let base="Carry Brook "+suffix
        let file=app.cells.matching(NSPredicate(format:"label BEGINSWITH %@ OR identifier BEGINSWITH %@",base,base)).firstMatch
        let local=pad ? "On My iPad":"On My iPhone"
        let folder=app.cells.matching(NSPredicate(format:"label == %@ OR identifier == %@",local,local)).firstMatch
        let browse=button("Browse")
        if !file.waitForExistence(timeout:2) {
            if !folder.exists,browse.waitForExistence(timeout:3),browse.isHittable {browse.tap()}
            if folder.waitForExistence(timeout:3),folder.isHittable {folder.tap()}
        }
        XCTAssertTrue(file.wait(for:\.isHittable,toEqual:true,timeout:8))
        file.tap()
        let open=button("Open")
        if open.waitForExistence(timeout:2),open.isEnabled {open.tap()}
        XCTAssertTrue(app.textFields.matching(NSPredicate(format:"value == 'Brook timetable'")).firstMatch.waitForExistence(timeout:7))
        app.revealRow(entry)
        XCTAssertEqual(entry.value as? String,"Not selected")
    }
    private func apply() {
        tap("Import selected changes")
        tap("Apply 1 selected")
        XCTAssertTrue(entry.waitForNonExistence(timeout:7))
        let receipt=app.staticTexts["Calendar file result"].firstMatch
        app.revealRow(receipt,up:false)
        XCTAssertTrue(receipt.label.contains("Saved 1 selected entries on this device."))
        XCTAssertFalse(button("Account & devices").exists)
    }
    func testImportOriginalTimetable() {
        choose("First")
        XCTAssertTrue(entry.isEnabled)
        XCTAssertTrue(entry.label.contains("Excludes") && entry.label.contains("Cancels"))
        entry.tap()
        XCTAssertEqual(entry.value as? String,"Selected")
        apply()
    }
    func testReimportAndChooseRestoredDate() {
        choose("First")
        XCTAssertFalse(entry.isEnabled)
        XCTAssertTrue(entry.label.contains("Already imported"))
        choose("Revised")
        XCTAssertTrue(entry.isEnabled)
        XCTAssertTrue(entry.label.contains("moves to"))
        entry.tap()
        tap("Review skipped and cancelled dates")
        func choice(_ label:String)->XCUIElement {
            app.switches.matching(NSPredicate(format:"identifier BEGINSWITH 'calendar.return.' AND label CONTAINS %@",label)).firstMatch
        }
        let skipped=choice("Reopen skipped date"),cancelled=choice("Reopen cancelled date")
        app.revealRow(skipped)
        XCTAssertEqual(skipped.value as? String,"0")
        app.revealRow(cancelled)
        XCTAssertEqual(cancelled.value as? String,"0")
        // SwiftUI exposes the label and switch as one wide row.
        cancelled.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
            .withOffset(CGVector(dx:-25,dy:0)).tap()
        let selected=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:cancelled)
        XCTAssertEqual(XCTWaiter.wait(for:[selected],timeout:4),.completed)
        app.revealRow(skipped,up:false)
        XCTAssertEqual(skipped.value as? String,"0")
        apply()
    }
    func testRevisedFileIsCurrentAcrossRelaunch() {
        choose("Revised")
        XCTAssertFalse(entry.isEnabled)
        XCTAssertTrue(entry.label.contains("Already imported"))
        app.revealRow(button("Import selected changes"))
        XCTAssertFalse(button("Import selected changes").isEnabled)
        XCTAssertFalse(button("Review skipped and cancelled dates").exists)
    }
}
#endif
