#if targetEnvironment(simulator) && CARRY_RECOVERY
import XCTest

extension HandoffTests {
    private func copyLabel(_ text:String)->XCUIElement {
        let label=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch
        if !label.waitForExistence(timeout:8) {app.revealRow(label)}
        return label
    }
    private func copyButton(_ name:String) {
        let control=app.buttons[name].firstMatch
        if !control.waitForExistence(timeout:5) || !control.isHittable {app.revealRow(control)}
        XCTAssertTrue(control.wait(for:\.isEnabled,toEqual:true,timeout:15))
        control.tap()
    }
    private func previewedCopy() {
        XCTAssertTrue(copyLabel("folder 71001 · Study notes").label.hasSuffix(".txt"))
        XCTAssertTrue(copyLabel(first).label.contains("Riverside notes"))
    }
    private func deliveredCopy() {
        waitForText(first)
        navigationMenu("Review & alerts")
        copyButton("Results")
        copyButton("Decision Preview sample copy")
        XCTAssertTrue(copyLabel("Verified the sample copy locally").exists)
        XCTAssertFalse(app.buttons["Create sample copy"].exists)
        copyButton("Check both files")
        XCTAssertTrue(copyLabel("Copy matches the approved contents").exists)
        XCTAssertFalse(app.buttons["Create sample copy"].exists)
    }
    func testPrepareSelectedBoxCopy()throws {
        try signIn()
        waitForText(first)
        navigationMenu("Files & sources")
        copyButton("Box sources")
        copyButton("Export a copy")
        copyButton("Preview copy")
        previewedCopy()
        app.revealRow(app.buttons["Approve this version"].firstMatch)
        XCTAssertFalse(app.buttons["Create sample copy"].exists)
        app.terminate()
    }
    func testApproveSingleBoxCopy()throws {
        try signIn()
        waitForText(first)
        navigationMenu("Review & alerts")
        copyButton("Decision Preview sample copy")
        previewedCopy()
        copyButton("Approve this version")
        copyButton("Create sample copy")
        XCTAssertTrue(copyLabel("Verified the sample copy locally").exists)
        XCTAssertFalse(app.buttons["Create sample copy"].exists)
        app.terminate()
    }
    func testRecheckDeliveredCopyOnPhone() {
        deliveredCopy()
        XCTAssertTrue(copyLabel("Original matches the imported revision").exists)
        app.terminate()
    }
    func testTellChangedOriginalFromDeliveredCopy() {
        deliveredCopy()
        XCTAssertTrue(copyLabel("The original has changed").exists)
        XCTAssertFalse(app.staticTexts["Original matches the imported revision"].exists)
        app.terminate()
    }
}
#endif
