#if targetEnvironment(simulator) && CARRY_RECOVERY
import XCTest

final class StudyHandoff:XCTestCase {
    func testReadBesideDraftAndReopen() {
        continueAfterFailure=false
        let app=XCUIApplication()
        guard let run=ProcessInfo.processInfo.environment["CARRY_TEST_RUN"],run.utf8.count==15,
              run.range(of:"^recovery-[A-Za-z0-9]{6}$",options:.regularExpression) != nil else {
            return XCTFail("Run with a private Carry Test fixture.")
        }
        app.launchEnvironment["CARRY_TEST_RUN"]=run
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let back=app.buttons["Back to note"]
        if back.waitForExistence(timeout:3){back.tap()}
        app.buttons["New note"].firstMatch.tap()
        if back.waitForExistence(timeout:4){back.tap()}
        let text=app.textViews["Note text"]
        XCTAssertTrue(text.waitForExistence(timeout:6))
        text.tap()
        text.typeText("Twelve herons.")
        if app.buttons["Done"].firstMatch.exists {app.buttons["Done"].firstMatch.tap()}
        let choose=app.buttons["Choose a reference"]
        if !choose.exists {app.buttons["Study beside note"].tap()}
        XCTAssertTrue(choose.waitForExistence(timeout:5))
        if app.buttons["River chart.pdf"].firstMatch.exists {app.buttons["River chart.pdf"].firstMatch.tap()}
        let pages=app.buttons["PDF pages"]
        XCTAssertTrue(pages.waitForExistence(timeout:8))
        if pages.value as? String=="Page 2 of 2" {app.buttons["Previous PDF page"].tap()}
        app.buttons["Next PDF page"].tap()
        func secondPage()->Bool {
            let condition=NSPredicate(format:"value == %@","Page 2 of 2")
            let event=XCTNSPredicateExpectation(predicate:condition,object:pages)
            return XCTWaiter.wait(for:[event],timeout:10) == .completed
        }
        XCTAssertTrue(secondPage())
        app.buttons["PDF tools"].tap()
        app.buttons["Page note"].tap()
        let field=app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:5))
        if field.value as? String != "Chart at noon" {
            field.tap()
            field.typeText("Chart at noon")
        }
        app.alerts.buttons["Keep note"].tap()
        XCTAssertTrue(app.buttons["Chart at noon"].waitForExistence(timeout:6))
        XCTAssertEqual(text.value as? String,"Twelve herons.")
        app.buttons["Write"].tap()
        XCTAssertTrue(back.waitForExistence(timeout:5))
        XCTAssertFalse(pages.exists)
        back.tap()
        XCTAssertTrue(pages.waitForExistence(timeout:8))
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(secondPage())
        XCTAssertTrue(app.buttons["Chart at noon"].exists)
        XCTAssertEqual(text.value as? String,"Twelve herons.")
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
    }
}
#endif
