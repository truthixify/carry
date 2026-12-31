#if targetEnvironment(simulator) && CARRY_RECOVERY
import XCTest

extension HandoffTests {
    private var uploadName:String {"Shoreline inventory.txt"}
    private func uploadRow(_ detail:String)->XCUIElement {
        app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS %@",uploadName,detail)).firstMatch
    }
    private func openTransferButton(_ identifier:String,scroll:Bool=true,file:StaticString=#filePath,line:UInt=#line){
        let control=app.buttons[identifier].firstMatch
        if scroll {app.revealRow(control,file:file,line:line)}
        XCTAssertTrue(control.wait(for:\.isHittable,toEqual:true,timeout:15),file:file,line:line)
        XCTAssertTrue(control.wait(for:\.isEnabled,toEqual:true,timeout:15),file:file,line:line)
        control.tap()
    }

    func testChooseReplyLanguageAfterRetry() {
        waitForText(first)
        openTransferButton("Account & devices",scroll:false)
        openTransferButton("account.data",scroll:false)
        openTransferButton("region.open",scroll:false)
        openTransferButton("region.replies")
        openTransferButton("العربية",scroll:false)
        openTransferButton("region.save")
        XCTAssertTrue(app.navigationBars["Account & data"].firstMatch.waitForExistence(timeout:18))
        app.terminate()
    }

    func testTabletFindsSavedPassageAndExcludesUnfiledCapture()throws {
        try signIn()
        waitForText(first)
        func openSavedQuestion(){
            openTransferButton("Note options",scroll:false)
            let item=app.buttons["note.ask"].firstMatch
            if item.waitForExistence(timeout:2) {openTransferButton("note.ask",scroll:false)}
            else {openTransferButton("Ask Carry",scroll:false)}
            XCTAssertTrue(app.navigationBars["Ask Carry"].firstMatch.waitForExistence(timeout:12))
            // A SwiftUI form picker can expose its selected row as a pop-up
            // value or as a separate text element. Require the saved revision.
            let version="Riverside notes · v1"
            let source=app.descendants(matching:.any).matching(NSPredicate(
                format:"value CONTAINS %@ OR label CONTAINS %@",version,version)).firstMatch
            if !source.waitForExistence(timeout:10) {
                let display=XCTAttachment(screenshot:app.screenshot())
                display.name="Isolated source selection"
                add(display)
                XCTFail("The saved source picker did not show Riverside notes revision 1.")
            }
        }
        openSavedQuestion()
        func request(_ words:String,expecting answer:String,returnToNote:Bool=false) {
            let field=app.descendants(matching:.any).matching(identifier:"ask.request").firstMatch
            let ask=app.buttons["Ask"].firstMatch
            app.revealRow(field,up:false)
            field.tap()
            field.typeText(words)
            if returnToNote {
                openTransferButton("Close",scroll:false)
                waitForText(first)
                openSavedQuestion()
                app.revealRow(field,up:false)
                XCTAssertEqual(field.value as? String,words)
            }
            app.revealRow(ask)
            XCTAssertTrue(ask.isEnabled)
            ask.tap()
            let reply=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",answer)).firstMatch
            app.revealRow(reply)
            XCTAssertTrue(reply.exists)
        }
        request("Chercher Shoreline",expecting:"لا يوجد مقطع أو موضع محفوظ مطابق")
        XCTAssertFalse(app.buttons["Open original"].exists)
        XCTAssertFalse(app.staticTexts[uploadName].exists)
        request("Chercher first reading",expecting:"الكلمات نفسها في الملاحظة المحفوظة",returnToNote:true)
        XCTAssertTrue(app.staticTexts[first].firstMatch.waitForExistence(timeout:6))
        openTransferButton("Open original")
        XCTAssertTrue(app.buttons["Back to note"].firstMatch.waitForExistence(timeout:12))
        waitForText(first)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        app.terminate()
    }

    func testStartTemporaryUpload(){
        waitForText(first)
        navigationMenu("Quick capture")
        openTransferButton("Files, camera & voice",scroll:false)
        let file=app.buttons.matching(NSPredicate(format:"label CONTAINS %@",uploadName)).firstMatch
        app.revealRow(file)
        file.tap()
        XCTAssertTrue(app.navigationBars["Review file"].firstMatch.waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["capture.expand"].firstMatch.waitForExistence(timeout:10))
        let excerpt=app.staticTexts["capture.excerpt"].firstMatch
        app.revealRow(excerpt)
        XCTAssertTrue(excerpt.label.hasPrefix("Observe the bank."))
        XCTAssertLessThanOrEqual(excerpt.label.count,240)
        openTransferButton("Send to workspace")
        let local=uploadRow("Waiting for sync")
        app.revealRow(local)
        XCTAssertTrue(local.exists)
        XCTAssertFalse(uploadRow("Synced").exists)
        app.terminate()
    }

    func testReleaseTemporaryUpload(){
        waitForText(first)
        openTransferButton("Account & devices",scroll:false)
        openTransferButton("account.data",scroll:false)
        XCTAssertTrue(app.buttons["region.open"].firstMatch.waitForExistence(timeout:12))
        openTransferButton("usage.open")
        XCTAssertTrue(app.navigationBars["Usage & limits"].firstMatch.waitForExistence(timeout:12))
        openTransferButton("usage.release")
        let prompt=app.alerts.firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout:10))
        let confirm=prompt.buttons["Release reserved space"].firstMatch
        let cancel=prompt.buttons["Cancel"].firstMatch
        XCTAssertTrue(confirm.exists)
        XCTAssertTrue(cancel.wait(for:\.isHittable,toEqual:true,timeout:10))
        cancel.tap()
        XCTAssertTrue(prompt.waitForNonExistence(timeout:10))
        XCTAssertTrue(app.buttons["usage.release"].firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(app.staticTexts["usage.releaseMessage"].exists)
        openTransferButton("usage.release")
        XCTAssertTrue(prompt.waitForExistence(timeout:10))
        XCTAssertTrue(confirm.wait(for:\.isHittable,toEqual:true,timeout:10))
        confirm.tap()
        let released=app.staticTexts["usage.releaseMessage"].firstMatch
        XCTAssertTrue(released.waitForExistence(timeout:20))
        XCTAssertEqual(released.label,"Reserved space released. Your local files are unchanged.")
        XCTAssertTrue(app.buttons["usage.release"].firstMatch.waitForNonExistence(timeout:15))
        app.terminate()
    }

    func testRetryReleasedCapture(){
        waitForText(first)
        navigationMenu("Quick capture")
        let local=uploadRow("Upload paused")
        app.revealRow(local)
        XCTAssertFalse(uploadRow("Synced").exists)
        local.tap()
        openTransferButton("Retry capture")
        XCTAssertTrue(app.buttons["Retry capture"].firstMatch.waitForNonExistence(timeout:25))
        app.terminate()
        app.launchResumingNote()
        waitForText(first)
        navigationMenu("Quick capture")
        let result=uploadRow("Synced")
        app.revealRow(result)
        XCTAssertTrue(result.exists)
        XCTAssertFalse(local.exists)
    }
}
#endif
