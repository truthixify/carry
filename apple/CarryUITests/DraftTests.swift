import XCTest

final class DraftTests: XCTestCase {
    private func localNotebook()->XCUIApplication {
        let app=XCUIApplication()
        #if CARRY_RECOVERY
        // Keep the same isolated local notebook across all cold launches.
        app.launchEnvironment["CARRY_TEST_RUN"]="recovery-"+String(UUID().uuidString.prefix(6))
        #endif
        return app
    }

    func testAllNotesOpensBeforeLastEditor() throws {
        continueAfterFailure=false
        let app=localNotebook()
        let pad=UIDevice.current.userInterfaceIdiom == .pad
        let title=app.descendants(matching:.any).matching(identifier:"Note title").firstMatch
        let editor=app.textViews["Note text"].firstMatch
        let back=app.buttons["Back to note"].firstMatch
        let brand=app.descendants(matching:.any).matching(identifier:"carry.brand").firstMatch
        let river=app.buttons["Open note Riverside notes"].firstMatch
        let clarity=app.buttons["Open note Clarity after rain"].firstMatch
        func capture(_ name:String) {
            let image=XCTAttachment(screenshot:app.screenshot())
            image.name=name
            image.lifetime = .keepAlways
            add(image)
        }
        func create(_ name:String,_ body:String) {
            let add=app.buttons["New note"].firstMatch
            XCTAssertTrue(add.wait(for:\.isHittable,toEqual:true,timeout:6))
            add.tap()
            if pad {
                XCTAssertTrue(back.wait(for:\.isHittable,toEqual:true,timeout:5))
                back.tap()
            }
            XCTAssertTrue(title.wait(for:\.isHittable,toEqual:true,timeout:6))
            title.tap()
            title.typeText(name)
            editor.tap()
            editor.typeText(body)
            XCTAssertEqual(editor.value as? String,body)
            if app.buttons["Done"].firstMatch.exists {app.buttons["Done"].firstMatch.tap()}
        }
        func assertList(file:StaticString=#filePath,line:UInt=#line) {
            XCTAssertTrue(clarity.wait(for:\.isHittable,toEqual:true,timeout:10),file:file,line:line)
            XCTAssertTrue(river.isHittable,file:file,line:line)
            XCTAssertTrue(app.staticTexts["All notes"].firstMatch.exists,file:file,line:line)
            XCTAssertTrue(app.textFields["notes.search"].firstMatch.isHittable,file:file,line:line)
            XCTAssertFalse(title.exists || editor.exists || back.exists,file:file,line:line)
            XCTAssertFalse(app.navigationBars.buttons["Refresh workspace"].exists,file:file,line:line)
        }
        app.launch()
        if app.buttons["Open on-device drafts"].firstMatch.exists {app.buttons["Open on-device drafts"].firstMatch.tap()}
        #if CARRY_RECOVERY
        if pad {XCTAssertTrue(back.waitForExistence(timeout:5))}
        else {XCTAssertTrue(editor.waitForExistence(timeout:5))}
        #endif
        if back.waitForExistence(timeout:1) {back.tap()}
        XCTAssertTrue(app.buttons["Sign in"].firstMatch.waitForExistence(timeout:8))
        create("Riverside notes","The first reading was clear. A heron arrived.")
        create("Clarity after rain","Compare both readings after tomorrow’s field visit.")
        app.terminate()
        app.launch()
        assertList()
        capture("All notes")
        if !pad {app.buttons["Spaces"].firstMatch.tap()}
        XCTAssertTrue(brand.waitForExistence(timeout:5))
        XCTAssertEqual(brand.label,"Carry")
        XCTAssertLessThanOrEqual(brand.frame.minX-app.frame.minX,36)
        if pad {
            XCTAssertGreaterThan(brand.frame.width,60)
            XCTAssertLessThan(brand.frame.maxY,app.buttons["notes.home"].firstMatch.frame.minY)
        } else {
            XCTAssertLessThanOrEqual(brand.frame.width,44)
            XCTAssertTrue(app.navigationBars["Carry"].exists)
            XCTAssertTrue(app.buttons["New note"].firstMatch.isHittable)
        }
        XCTAssertFalse(app.navigationBars.buttons["Refresh workspace"].exists)
        if !pad {
            capture("Carry header")
            app.buttons["notes.home"].firstMatch.tap()
            assertList()
        }
        river.tap()
        XCTAssertTrue(title.waitForExistence(timeout:6))
        XCTAssertEqual(title.value as? String,"Riverside notes")
        XCTAssertEqual(editor.value as? String,"The first reading was clear. A heron arrived.")
        app.buttons[pad ? "Write":"Edit document"].firstMatch.tap()
        let tool=app.buttons[pad ? "Notebook pages":"Insert section"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout:6))
        app.terminate()
        app.launch()
        assertList()
        XCTAssertFalse(tool.exists)
        XCTAssertEqual(river.value as? String,"Last opened")
        app.openPreviousNoteIfListed()
        XCTAssertTrue(tool.waitForExistence(timeout:6))
        back.tap()
        let location=app.buttons["notes.location"].firstMatch
        XCTAssertTrue(location.wait(for:\.isHittable,toEqual:true,timeout:6))
        location.tap()
        assertList()
        clarity.tap()
        XCTAssertTrue(title.waitForExistence(timeout:6))
        XCTAssertEqual(title.value as? String,"Clarity after rain")
        XCTAssertEqual(editor.value as? String,"Compare both readings after tomorrow’s field visit.")
        app.terminate()
    }

    func testLocalDraftSurvivesRotationAndRelaunch() throws {
        continueAfterFailure = false
        let app = localNotebook()
        app.launch()
        let guest=app.buttons["Open on-device drafts"]
        if guest.waitForExistence(timeout:3) {guest.tap()}
        app.openPreviousNoteIfListed()
        if app.buttons["Back to note"].waitForExistence(timeout:2) { app.buttons["Back to note"].tap() }
        let id = String(UUID().uuidString.prefix(6))
        let title = "Pond \(id)"
        let text = "A family of four ducks"
        let editor = app.textViews["Note text"]
        let heading = app.descendants(matching:.any).matching(identifier:"Note title").firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout:12))
        app.buttons["New note"].firstMatch.tap()
        if app.buttons["Back to note"].waitForExistence(timeout:2) { app.buttons["Back to note"].tap() }
        XCTAssertTrue(heading.waitForExistence(timeout:6))
        heading.tap()
        heading.typeText(title)
        editor.tap()
        editor.typeText(text)
        XCTAssertEqual(editor.value as? String,text)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(editor.value as? String,text)
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        app.launch()
        let saved=app.buttons["Open note "+title].firstMatch
        XCTAssertTrue(saved.wait(for:\.isHittable,toEqual:true,timeout:10))
        XCTAssertFalse(editor.exists)
        saved.tap()
        XCTAssertTrue(editor.waitForExistence(timeout:10))
        XCTAssertEqual(heading.value as? String,title)
        XCTAssertEqual(editor.value as? String,text)
        let sync=app.buttons["Sign in"]
        XCTAssertTrue(sync.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier:"Sign in").count,1)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.textFields["Service address"].exists)
        XCTAssertFalse(app.secureTextFields["Passphrase"].exists)
        XCTAssertFalse(app.buttons["Connect"].exists)
        XCTAssertFalse(app.buttons["Continue with Email"].exists)
        XCTAssertFalse(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.buttons["Continue with Google"].exists)
        XCTAssertEqual(editor.value as? String,text)
    }
}
