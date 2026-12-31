#if targetEnvironment(simulator)
import XCTest

// Run these stages in order with one disposable identity. Test only
// controls and rendered results. The service checks receipts separately.
extension HandoffTests {
    private var exercise:String {"David paid for ten lessons and has attended five."}
    private func reachTool(_ element:XCUIElement,file:StaticString=#filePath,line:UInt=#line){
        // A tablet Form may prefetch rows outside the sheet. Bring the
        // row inside its own scroll view before asking XCTest to hit it.
        for step in 0...9 {
            if element.waitForExistence(timeout:step==0 ? 2:1) {
                let form=app.collectionViews.containing(NSPredicate(format:"label == %@ AND identifier == %@",element.label,element.identifier)).firstMatch
                let box=element.frame
                if !box.isEmpty,(!form.exists || form.frame.insetBy(dx:0,dy:16).contains(CGPoint(x:box.midX,y:box.midY))),
                   element.isHittable {
                    XCTAssertTrue(element.isEnabled,file:file,line:line)
                    return
                }
            }
            if step<9 {app.swipeUp(velocity:.slow)}
        }
        add(XCTAttachment(screenshot:app.screenshot()))
        XCTFail("Could not reach the tool control",file:file,line:line)
    }
    private func chooseTool(_ label:String,file:StaticString=#filePath,line:UInt=#line){
        let button=app.buttons[label].firstMatch
        reachTool(button,file:file,line:line)
        button.tap()
    }
    private func openToolMenu(existing:Bool=true){
        chooseTool("Note options")
        chooseTool("Switchbook")
        XCTAssertTrue(app.buttons[existing ? "tool.existing":"Choose records"].firstMatch.waitForExistence(timeout:8))
    }
    private func approveTool(_ label:String,file:StaticString=#filePath,line:UInt=#line){
        let button=app.buttons["tool.approve"].firstMatch
        reachTool(button,file:file,line:line)
        XCTAssertEqual(button.label,label,file:file,line:line)
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout:6),file:file,line:line)
    }
    func testCreateRegisterPreview()throws {
        try signIn()
        chooseTool("Create a note")
        XCTAssertTrue(title.waitForExistence(timeout:8))
        title.tap();title.typeText("Attendance notes")
        editor.tap();editor.typeText(exercise)
        save()
        openToolMenu(existing:false)
        chooseTool("Choose records")
        chooseTool("Review 2 records")
        approveTool("Save preview")
        let link=app.buttons["Open saved preview"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout:15))
        chooseTool("Open saved preview")
        chooseTool("Review activation")
        approveTool("Activate tool")
        XCTAssertTrue(app.buttons["Change controls or rules"].firstMatch.waitForExistence(timeout:15))
        app.terminate()
    }
    func testReviewLessonOnTablet()throws {
        try signIn()
        waitForText(exercise)
        openToolMenu()
        chooseTool("tool.existing")
        let rate=app.staticTexts["Active · v3 · schema 1 · rule 2"].firstMatch
        // The driver may resume after a saved rate. Never charge or edit twice.
        if !rate.waitForExistence(timeout:3) {
            XCTAssertTrue(app.staticTexts["Active · v2 · schema 1 · rule 1"].firstMatch.waitForExistence(timeout:5))
            chooseTool("Change controls or rules")
            let phrase=app.textFields["tool.request"].firstMatch
            reachTool(phrase)
            phrase.tap()
            phrase.typeText("From today, paired lessons use half a credit.")
            chooseTool("Review request")
            chooseTool("Compare before and after")
            chooseTool("tool.try.link")
            let controls=app.navigationBars["Try a control"].firstMatch
            XCTAssertTrue(controls.waitForExistence(timeout:6))
            chooseTool("tool.try.control")
            chooseTool("Paired lesson")
            chooseTool("tool.try")
            let previous=app.staticTexts.matching(NSPredicate(format:"label ENDSWITH %@ OR value == %@","4 credits","4 credits")).firstMatch
            if !previous.waitForExistence(timeout:4) {reachTool(previous)}
            XCTAssertTrue(previous.exists)
            assertBalance()
            controls.buttons.firstMatch.tap()
            XCTAssertTrue(controls.waitForNonExistence(timeout:6))
            approveTool("Apply rule")
        }
        XCTAssertTrue(rate.waitForExistence(timeout:15))
        chooseTool("tool.row")
        chooseTool("Paired lesson")
        approveTool("Add record")
        assertBalance()
        app.terminate()
    }
    private func assertBalance(){
        let label=app.staticTexts.matching(NSPredicate(format:"label ENDSWITH %@ OR value == %@","4.5 credits","4.5 credits")).firstMatch
        if !label.waitForExistence(timeout:5){reachTool(label)}
        XCTAssertTrue(label.exists)
    }
    func testReadRegisterOnPhone()throws {
        waitForText(exercise)
        let refresh=app.buttons["Refresh"].firstMatch
        XCTAssertTrue(refresh.wait(for:\.isHittable,toEqual:true,timeout:8))
        refresh.tap()
        openToolMenu()
        chooseTool("tool.existing")
        assertBalance()
        app.terminate()
    }
}
#endif
