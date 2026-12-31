#if targetEnvironment(simulator)
import XCTest

// Run individual stages in order against the throwaway development service.
final class HandoffTests: XCTestCase {
    let app = XCUIApplication()
    let first = "The first reading was clear."
    let second = " A heron arrived."
    let third = " Recorded by the bridge."
    let last = " Rain began at noon."
    var editor: XCUIElement { app.textViews["Note text"] }
    var title: XCUIElement { app.descendants(matching:.any).matching(identifier:"Note title").firstMatch }

    override func setUp() {
        continueAfterFailure = false
        #if CARRY_RECOVERY
        // Forward only the local runner’s invented, disposable identity.
        let env=ProcessInfo.processInfo.environment
        guard let run=env["CARRY_TEST_RUN"],run.utf8.count==15,
              run.range(of:"^recovery-[A-Za-z0-9]{6}$",options:.regularExpression) != nil,
              let user=env["CARRY_HANDOFF_USER"],let secret=env["CARRY_HANDOFF_PASS"],
              user.range(of:"^river-[0-9a-f]{12}$",options:.regularExpression) != nil,
              secret.range(of:"^[0-9a-f]{32}$",options:.regularExpression) != nil else {
            XCTFail("Run the disposable recovery driver on its dedicated simulator.")
            return
        }
        app.launchEnvironment["CARRY_TEST_RUN"]=run
        app.launchEnvironment["CARRY_HANDOFF_USER"]=user
        app.launchEnvironment["CARRY_HANDOFF_PASS"]=secret
        #endif
        app.launchResumingNote()
    }

    func browseAllNotes(file:StaticString=#filePath,line:UInt=#line) {
        let side=app.buttons.matching(NSPredicate(format:"label CONTAINS[c] 'Show Sidebar'")).firstMatch
        let button=app.buttons["notes.home"].firstMatch
        if (!button.exists || !button.isHittable),side.exists && side.isHittable {side.tap()}
        XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:6),file:file,line:line)
        button.tap()
        XCTAssertTrue(app.textFields["notes.search"].firstMatch.wait(for:\.isHittable,toEqual:true,timeout:8),file:file,line:line)
        XCTAssertFalse(editor.isHittable,file:file,line:line)
    }

    func testOneHostedSignInEntry() {
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2) {back.tap()}
        let button=app.buttons["Sign in"].firstMatch
        XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:8))
        XCTAssertEqual(app.buttons.matching(identifier:"Sign in").count,1)
        for label in ["Continue with Apple","Continue with Google","Continue with Email",
                      "Recover by email","Sign in with WorkOS","Use an existing test account","Connect"] {
            XCTAssertFalse(app.buttons[label].exists)
        }
        XCTAssertFalse(app.textFields["Service address"].exists)
        XCTAssertFalse(app.textFields["Username"].exists)
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testOpenAndCancelHostedSignIn() {
        testOneHostedSignInEntry()
        let hasEditor=editor.exists
        let text=hasEditor ? editor.value as? String : nil
        let button=app.buttons["Sign in"].firstMatch
        for _ in 1...2 {
            button.tap()
            let web=app.webViews.firstMatch
            XCTAssertTrue(web.waitForExistence(timeout:20))
            XCTAssertTrue(web.textFields.firstMatch.wait(for:\.isHittable,toEqual:true,timeout:25))
            XCTAssertFalse(app.navigationBars["Review"].exists)
            XCTAssertFalse(app.buttons["Copy draft and continue"].exists)
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(web.waitForNonExistence(timeout:12))
            XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:8))
            XCTAssertEqual(editor.exists,hasEditor)
            if hasEditor {XCTAssertEqual(editor.value as? String,text)}
        }
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(button.waitForExistence(timeout:8))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertEqual(editor.exists,hasEditor)
        if hasEditor {XCTAssertEqual(editor.value as? String,text)}
    }

    // This system sheet may already appear in the accessibility tree during
    // its presentation. Don't proceed to an obscured button in Carry.
    private func declineTestCredentialStorage() {
        let decline = app.descendants(matching:.any).matching(identifier:"Save Password?").firstMatch.buttons["Not Now"].firstMatch
        guard decline.waitForExistence(timeout:4) else { return }
        XCTAssertTrue(decline.wait(for:\.isHittable,toEqual:true,timeout:6))
        decline.tap()
        if !decline.waitForNonExistence(timeout:3) {
            XCTAssertTrue(decline.isHittable)
            decline.tap()
        }
        XCTAssertTrue(decline.waitForNonExistence(timeout:6))
    }

    func signIn(copy:Bool? = nil) throws {
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2) {back.tap()}
        let button=app.buttons["Sign in"].firstMatch
        if !button.waitForExistence(timeout:4) {
            XCTAssertTrue(app.buttons["Account & devices"].firstMatch.exists)
            XCTAssertFalse(app.webViews.firstMatch.exists)
            return
        }
        #if CARRY_RECOVERY
        XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:8))
        button.tap()
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate { [app] _,_ in
            (app.textFields["notes.search"].firstMatch.exists && !app.buttons["Sign in"].firstMatch.exists) ||
                app.buttons["Account & devices"].firstMatch.exists ||
                app.buttons["Copy draft and continue"].firstMatch.exists ||
                app.buttons["Open this account"].firstMatch.exists
        },object:app)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:15),.completed)
        #else
        try HostedAccountTest(app:app).open()
        declineTestCredentialStorage()
        #endif
        confirmAccount(copy)
        XCTAssertTrue(button.waitForNonExistence(timeout:10))
        if copy != true {app.openPreviousNoteIfListed()}
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    private func confirmAccount(_ copy:Bool?) {
        let accept=app.buttons["Copy draft and continue"].firstMatch
        let decline=app.buttons["Continue without copying"].firstMatch
        if copy != nil || decline.waitForExistence(timeout:1) {
            XCTAssertTrue(accept.waitForExistence(timeout:10))
            XCTAssertTrue(decline.exists)
            XCTAssertTrue(app.buttons["Use another account"].exists)
            if copy==true {accept.tap()} else {decline.tap()}
            XCTAssertTrue(decline.waitForNonExistence(timeout:12))
        } else if app.buttons["Open this account"].exists {
            app.buttons["Open this account"].tap()
        }
    }

    func waitForText(_ expected:String) {
        if !editor.exists && app.buttons["Back to note"].exists { app.buttons["Back to note"].tap() }
        let text = NSPredicate(format:"value == %@",expected)
        let check = XCTNSPredicateExpectation(predicate:text,object:editor)
        XCTAssertEqual(XCTWaiter.wait(for:[check],timeout:25),.completed)
    }

    func save() {
        let button = app.buttons["Save to workspace"]
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }
        XCTAssertTrue(button.waitForExistence(timeout:5))
        XCTAssertTrue(button.wait(for:\.isEnabled,toEqual:true,timeout:12))
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout:12))
        XCTAssertTrue(app.buttons["Saving…"].waitForNonExistence(timeout:24))
        if sheet.exists {
            XCTAssertTrue(app.buttons["Back to note"].exists)
            XCTAssertFalse(app.buttons["Retry save"].exists)
        } else {
            XCTAssertTrue(app.buttons["Refresh"].waitForExistence(timeout:5))
        }
    }

    private func showCounts() {
        waitForText(first)
        let profile = app.buttons["Account & devices"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout:10))
        profile.tap()
        XCTAssertTrue(app.staticTexts["Simulated worker"].firstMatch.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Count saved text"].exists)
    }
    func testRequestCount() {
        showCounts()
        let request = app.buttons["Simulate text count"]
        XCTAssertTrue(request.waitForExistence(timeout:8))
        request.tap()
        XCTAssertTrue(app.buttons["Cancel count"].waitForExistence(timeout:12))
        XCTAssertTrue(app.buttons["Check progress"].exists)
    }
    func testCancelAndRequestCount() throws {
        try signIn()
        showCounts()
        let cancel = app.buttons["Cancel count"]
        XCTAssertTrue(cancel.waitForExistence(timeout:10))
        // The next automatic read is held until this cancellation commits.
        try barrier("observing")
        XCTAssertTrue(cancel.wait(for:\.isHittable,toEqual:true,timeout:8))
        XCTAssertTrue(cancel.isEnabled)
        cancel.tap()
        XCTAssertTrue(app.staticTexts["Revision 1 · Cancelled"].firstMatch.waitForExistence(timeout:8))
        try barrier("cancelled")
        XCTAssertFalse(cancel.waitForExistence(timeout:1.5),"A late read brought the cancelled request back.")
        XCTAssertTrue(app.staticTexts["Revision 1 · Cancelled"].firstMatch.exists)
        let offer = app.buttons["Simulate text count"]
        XCTAssertTrue(offer.waitForExistence(timeout:8))
        offer.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout:10))
    }
    func testReadCount() {
        showCounts()
        let cancel = app.buttons["Cancel count"]
        if cancel.exists {
            let refresh = app.buttons["Check progress"]
            if refresh.exists && refresh.isEnabled { refresh.tap() }
        }
        XCTAssertTrue(app.staticTexts["5 words · 28 characters"].firstMatch.waitForExistence(timeout:25))
        XCTAssertTrue(app.staticTexts["Revision 1 · Completed"].firstMatch.exists)
        XCTAssertFalse(cancel.exists)
        XCTAssertFalse(app.buttons["Simulate text count"].exists)
    }

    // Signals live only inside the disposable simulator's test runner.
    private func barrier(_ step:String) throws {
        let run = try XCTUnwrap(ProcessInfo.processInfo.environment["CARRY_HANDOFF_USER"])
        XCTAssertNotNil(run.range(of:"^river-[a-f0-9]{12}$",options:.regularExpression))
        let dir = URL.temporaryDirectory
        let signal = run + "-" + step
        try Data().write(to:dir.appending(path:signal))
        let ready = dir.appending(path:signal + "-ready").path
        let end = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath:ready) && Date() < end {
            Thread.sleep(forTimeInterval:0.1)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath:ready),"The test runner did not confirm \(step)")
    }

    func testLocalSaveInterruption() throws {
        let run = try XCTUnwrap(ProcessInfo.processInfo.environment["CARRY_HANDOFF_USER"])
        XCTAssertNotNil(run.range(of:"^river-[a-f0-9]{12}$",options:.regularExpression))
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let original = pad ? "The water is clear." : "A heron was here."
        let addition = pad ? " Three fish." : " Still waiting."
        let back = app.buttons["Back to note"]
        if back.waitForExistence(timeout:3) { back.tap() }
        XCTAssertTrue(app.buttons["Sign in"].waitForExistence(timeout:8))
        XCTAssertTrue(title.waitForExistence(timeout:5))
        title.tap()
        title.typeText(run)
        editor.tap()
        editor.typeText(original)
        waitForText(original)
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForText(original)
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        app.launchResumingNote()
        waitForText(original)
        XCTAssertEqual(title.value as? String,run)
        let start = editor.coordinate(withNormalizedOffset:CGVector(dx:0.97,dy:0))
        start.withOffset(CGVector(dx:0,dy:12)).tap()
        try barrier("durable")
        editor.typeText(addition)
        let retry = app.buttons["Retry local save"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["New note"].firstMatch.isEnabled)
        waitForText(original + addition)
        try barrier("blocked")
        XCTAssertTrue(retry.isEnabled)
        retry.tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout:8))
        waitForText(original + addition)
        app.terminate()
        app.launchResumingNote()
        waitForText(original + addition)
        XCTAssertEqual(title.value as? String,run)
        XCTAssertFalse(retry.exists)
        try barrier("typed")

        app.buttons["Write"].tap()
        expectStrokes(0)
        let touch = app.buttons["Draw with finger"]
        if touch.value as? String != "On" { touch.tap() }
        mark(0.22)
        expectStrokes(1)
        try barrier("firstpage")
        mark(0.56)
        expectStrokes(2)
        XCTAssertTrue(retry.waitForExistence(timeout:8))
        XCTAssertTrue(retry.isHittable)
        try barrier("inkblocked")
        retry.tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout:8))
        expectStrokes(2)
        try barrier("inkstored")
        app.terminate()
        app.launchResumingNote()
        expectStrokes(2)
        XCTAssertFalse(retry.exists)
        app.buttons["Back to note"].tap()
        waitForText(original + addition)
        XCTAssertEqual(title.value as? String,run)
    }

    func testCreateOnPhone() throws {
        #if !CARRY_RECOVERY
        // A staging check must never adopt a session already open on this device.
        testOneHostedSignInEntry()
        #endif
        try signIn()
        let create = app.buttons["Create a note"]
        XCTAssertTrue(create.waitForExistence(timeout:10))
        XCTAssertTrue(create.wait(for:\.isHittable,toEqual:true,timeout:10))
        create.tap()
        XCTAssertTrue(title.waitForExistence(timeout:10))
        title.tap()
        title.typeText("Riverside notes")
        editor.tap()
        editor.typeText(first)
        save()
        app.terminate()
        app.launchResumingNote()
        waitForText(first)
    }

    func testAppendOnTablet() throws {
        #if !CARRY_RECOVERY
        testOneHostedSignInEntry()
        #endif
        try signIn()
        waitForText(first)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        editor.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.8)).tap()
        editor.typeText(second)
        waitForText(first+second)
        save()
        app.terminate()
        app.launchResumingNote()
        waitForText(first+second)
    }

    func testReadTabletEditOnPhoneAndSignOut() {
        waitForText(first+second)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        app.terminate()
        app.launchResumingNote()
        waitForText(first+second)
        signOutAndLock()
    }

    func testEndTemporaryTabletSession() {
        waitForText(first+second)
        signOutAndLock()
    }

    func testReturnAfterRevocation() throws {
        XCTAssertTrue(app.buttons["Sign in"].waitForExistence(timeout:25))
        XCTAssertFalse(editor.exists)
        XCTAssertFalse(title.exists)
        try signIn()
        waitForText(first+second+third+last)
    }

    var sheet: XCUIElement {
        app.descendants(matching:.any).matching(identifier:"Handwriting canvas").firstMatch
    }

    func expectStrokes(_ count:Int) {
        let condition = NSPredicate(format:"value == %@",count==1 ? "1 stroke":"\(count) strokes")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:condition,object:sheet)],timeout:12),.completed)
    }

    func mark(_ y:CGFloat) {
        let point = sheet.coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:y))
        point.press(forDuration:0.06,thenDragTo:sheet.coordinate(withNormalizedOffset:CGVector(dx:0.72,dy:y+0.14)))
    }

    private let guestParagraph = "A shaded inlet."
    private let otherParagraph = "A dry channel."

    func revealSignOut() {
        XCTAssertTrue(app.buttons["account.data"].firstMatch.waitForExistence(timeout:8))
        let out=app.buttons["Sign out"].firstMatch
        // Form only materializes visible rows on narrow screens.
        for _ in 0..<4 {
            if out.exists && out.isHittable {break}
            app.swipeUp()
        }
        XCTAssertTrue(out.waitForExistence(timeout:8))
        XCTAssertTrue(out.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertTrue(out.wait(for:\.isEnabled,toEqual:true,timeout:5))
        out.tap()
    }

    func signOutAndLock() {
        app.buttons["Account & devices"].firstMatch.tap()
        revealSignOut()
        app.buttons["Sign out here"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Open on-device drafts"].waitForExistence(timeout:12))
        XCTAssertFalse(editor.exists || title.exists || sheet.exists)
        XCTAssertFalse(app.buttons["Open note Riverside notes"].exists)
    }

    func testDeclineGuestCopy() throws {
        expectStrokes(0)
        if app.buttons["Draw with finger"].value as? String != "On" { app.buttons["Draw with finger"].tap() }
        mark(0.24)
        expectStrokes(1)
        app.buttons["Back to note"].tap()
        title.tap()
        title.typeText("Riverside notes")
        editor.tap()
        editor.typeText(guestParagraph)
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }
        try signIn(copy:false)
        waitForText(otherParagraph)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        XCTAssertFalse(app.buttons["Save to workspace"].exists)
        app.buttons["Write"].tap()
        expectStrokes(0)
        app.buttons["Back to note"].tap()
        signOutAndLock()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Open on-device drafts"].waitForExistence(timeout:6))
        XCTAssertFalse(editor.exists || title.exists || sheet.exists)
        app.buttons["Open on-device drafts"].tap()
        app.openPreviousNoteIfListed()
        waitForText(guestParagraph)
        app.buttons["Write"].tap()
        expectStrokes(1)
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    func testCopyGuestAndRefuseUpload() throws {
        waitForText(guestParagraph)
        try signIn(copy:true)
        waitForText(guestParagraph)
        XCTAssertTrue(app.buttons["Save to workspace"].waitForExistence(timeout:6))
        app.buttons["Write"].tap()
        expectStrokes(1)
        app.buttons["Back to note"].tap()
        app.buttons["Save to workspace"].tap()
        XCTAssertTrue(app.staticTexts["Save too large. Your draft stays here."].firstMatch.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["Save to workspace"].isEnabled)
        XCTAssertFalse(app.buttons["Retry save"].exists)
        app.terminate()
    }

    func testRetryGuestUpload() {
        waitForText(guestParagraph)
        app.buttons["Write"].tap()
        expectStrokes(1)
        app.buttons["Back to note"].tap()
        save()
        waitForRevision(1,by:"iPad")
        app.terminate()
    }

    func testReadPrivateCopy() throws {
        try signIn()
        waitForText(guestParagraph)
        waitForRevision(1,by:"iPad")
        app.buttons["Write"].tap()
        expectStrokes(1)
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    private let pausedText = " Red reeds."

    func testLeavePrivateChangePending() {
        waitForText(guestParagraph)
        let line = editor.coordinate(withNormalizedOffset:CGVector(dx:0.97,dy:0))
        line.withOffset(CGVector(dx:0,dy:12)).tap()
        editor.typeText(pausedText)
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }
        waitForText(guestParagraph+pausedText)
        let save = app.buttons["Save to workspace"]
        XCTAssertTrue(save.wait(for:\.isEnabled,toEqual:true,timeout:10))
        save.tap()
        XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:12))
        app.terminate()
    }

    func testDiscardAfterSigningInAgain() throws {
        XCTAssertTrue(app.buttons["Open on-device drafts"].waitForExistence(timeout:15))
        try signIn()
        waitForText(guestParagraph+pausedText)
        let resume = app.buttons["Resume save"]
        XCTAssertTrue(resume.waitForExistence(timeout:10))
        app.terminate()
        app.launchResumingNote()
        waitForText(guestParagraph+pausedText)
        XCTAssertTrue(resume.waitForExistence(timeout:10))
        let discard = app.buttons["Discard local draft"]
        XCTAssertTrue(discard.wait(for:\.isEnabled,toEqual:true,timeout:10))
        let confirm = app.buttons["Discard draft"].firstMatch
        discard.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout:6))
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap() }
        else {
            // A popover cancels by tapping outside, without a separate Cancel row.
            app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.77)).tap()
        }
        XCTAssertTrue(confirm.waitForNonExistence(timeout:5))
        waitForText(guestParagraph+pausedText)
        XCTAssertTrue(resume.exists)
        discard.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout:6))
        confirm.tap()
        waitForText(guestParagraph)
        waitForRevision(1,by:"iPad")
        app.terminate()
        app.launchResumingNote()
        waitForText(guestParagraph)
        XCTAssertFalse(resume.exists || discard.exists || app.buttons["Retry save"].exists)
        app.terminate()
    }

    func testRevokePhoneAndSignInAsOtherOwner() throws {
        XCTAssertTrue(app.buttons["Open on-device drafts"].waitForExistence(timeout:20))
        XCTAssertFalse(editor.exists || title.exists || sheet.exists)
        try signIn()
        waitForText(otherParagraph)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        app.buttons["Write"].tap()
        expectStrokes(0)
        app.buttons["Back to note"].tap()
        signOutAndLock()
        app.terminate()
    }

    func testHostedTabletAddsPages() throws {
        try signIn()
        waitForText(first)
        waitForRevision(1,by:"iPhone")
        editor.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.8)).tap()
        editor.typeText(second)
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }
        waitForText(first+second)
        app.buttons["Write"].tap()
        expectStrokes(0)
        if app.buttons["Draw with finger"].value as? String != "On" { app.buttons["Draw with finger"].tap() }
        app.buttons["Pen"].tap()
        mark(0.23)
        expectStrokes(1)
        app.buttons["Highlighter"].tap()
        mark(0.54)
        expectStrokes(2)
        app.buttons["Add page"].tap()
        expectStrokes(0)
        app.buttons["Paper and options"].tap()
        app.buttons["Paper"].tap()
        app.buttons["Grid"].tap()
        app.buttons["Pen"].tap()
        mark(0.36)
        expectStrokes(1)
        save()
        app.buttons["Back to note"].tap()
        waitForRevision(2,by:"iPad")
        app.terminate()
    }

    private func showHostedPages(_ revision:Int, by label:String, firstPage:Int = 2) {
        waitForText(first+second+third+last)
        waitForRevision(revision,by:label)
        app.buttons["Write"].tap()
        let pages = app.buttons["Notebook pages"]
        XCTAssertTrue(pages.waitForExistence(timeout:6))
        if pages.value as? String == "Page 1 of 2" {
            expectStrokes(firstPage)
            app.buttons["Paper and options"].tap()
            app.buttons["Next page"].tap()
        }
        expectStrokes(1)
        app.buttons["Paper and options"].tap()
        app.buttons["Previous page"].tap()
        expectStrokes(firstPage)
        XCTAssertEqual(pages.value as? String,"Page 1 of 2")
    }

    func testHostedReopenTabletSave() {
        waitForText(first+second)
        waitForRevision(2,by:"iPad")
        app.buttons["Write"].tap()
        expectStrokes(1)
        app.buttons["Paper and options"].tap()
        app.buttons["Previous page"].tap()
        expectStrokes(2)
        XCTAssertFalse(app.buttons["Retry save"].exists)
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    func testHostedReadFinalText() {
        showHostedPages(4,by:"iPhone")
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    func testFirstGuestDrawingWithoutService() throws {
        XCTAssertEqual(UIDevice.current.userInterfaceIdiom,.pad)
        XCTAssertTrue(sheet.waitForExistence(timeout:10))
        XCTAssertFalse(editor.exists || title.exists || app.keyboards.firstMatch.exists)
        let touch=app.buttons["Draw with finger"]
        XCTAssertEqual(touch.value as? String,"Off")
        mark(0.25)
        expectStrokes(0)
        let options=app.buttons["Paper and options"]
        options.tap()
        app.buttons["Fit page"].tap()
        XCTAssertTrue(options.wait(for:\.isHittable,toEqual:true,timeout:5))
        let zoom=try XCTUnwrap(options.value as? String)
        touch.tap()
        app.buttons["Pen"].tap()
        mark(0.23)
        expectStrokes(1)
        mark(0.64)
        expectStrokes(2)
        try barrier("drawn")
        app.terminate()
        app.launchResumingNote()
        expectStrokes(2)
        try barrier("opened")
        XCTAssertEqual(options.value as? String,zoom)
        lassoOriginalStroke(top:0.23,expected:2)
        XCTAssertTrue(app.buttons["Undo"].wait(for:\.isEnabled,toEqual:true,timeout:8))
        try barrier("moved")
        app.buttons["Undo"].tap()
        expectStrokes(2)
        XCTAssertTrue(app.buttons["Redo"].wait(for:\.isEnabled,toEqual:true,timeout:8))
        try barrier("undone")
        app.buttons["Redo"].tap()
        expectStrokes(2)
        try barrier("redone")
        app.terminate()
        app.launchResumingNote()
        expectStrokes(2)
        XCTAssertFalse(editor.exists || title.exists || app.keyboards.firstMatch.exists)
        XCTAssertEqual(options.value as? String,zoom)
        try barrier("reopened")
        app.terminate()
    }

    private func lassoOriginalStroke(top:CGFloat, expected:Int) {
        if app.buttons["Draw with finger"].value as? String != "On" { app.buttons["Draw with finger"].tap() }
        app.buttons["Lasso"].tap()
        let center = sheet.coordinate(withNormalizedOffset:CGVector(dx:0.46,dy:top+0.07))
        // Sweep the length of the original stroke before moving the selection.
        let start = sheet.coordinate(withNormalizedOffset:CGVector(dx:0.19,dy:top-0.01))
        let end = sheet.coordinate(withNormalizedOffset:CGVector(dx:0.73,dy:top+0.15))
        start.press(forDuration:0.06,thenDragTo:end)
        center.press(forDuration:0.08,thenDragTo:sheet.coordinate(withNormalizedOffset:CGVector(dx:0.46,dy:top+0.19)))
        app.buttons["Pen"].tap()
        expectStrokes(expected)
    }

    private func moveOriginalStroke(top:CGFloat, expected:Int) {
        lassoOriginalStroke(top:top,expected:expected)
        XCTAssertTrue(app.buttons["Save to workspace"].waitForExistence(timeout:5))
        save()
        app.buttons["Back to note"].tap()
    }

    func testMoveCopiedStroke() {
        let text = guestParagraph+" Low tide. A shell on the bank."
        waitForText(text)
        waitForRevision(3,by:"iPhone")
        app.buttons["Write"].tap()
        expectStrokes(1)
        moveOriginalStroke(top:0.24,expected:1)
        waitForRevision(4,by:"iPad")
        app.terminate()
        app.launchResumingNote()
        waitForText(text)
        waitForRevision(4,by:"iPad")
        app.buttons["Write"].tap()
        expectStrokes(1)
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    func testHostedMoveOriginalStroke() {
        showHostedPages(4,by:"iPhone")
        moveOriginalStroke(top:0.23,expected:2)
        waitForRevision(5,by:"iPad")
        app.terminate()
    }

    func testHostedReadMovedStroke() {
        showHostedPages(5,by:"iPad")
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    private func addHostedLabel(_ label:String) {
        app.buttons["Paper and options"].tap()
        app.buttons["Add text to paper"].tap()
        let field=app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.tap()
        field.typeText(label)
        app.alerts.buttons["Add text"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout:5))
    }

    private func checkHostedLabels(_ visible:String,first:Bool) {
        app.buttons["Paper and options"].tap()
        app.buttons["View typed text"].tap()
        XCTAssertTrue(app.staticTexts[visible].waitForExistence(timeout:6))
        XCTAssertEqual(app.staticTexts["North bank"].exists,first)
        app.buttons["Done"].tap()
    }

    func testHostedLabelBothSheets() {
        showHostedPages(5,by:"iPad")
        addHostedLabel("North bank")
        openSheet(2,strokes:1)
        addHostedLabel("South bank")
        checkHostedLabels("South bank",first:true)
        save()
        app.buttons["Back to note"].tap()
        waitForRevision(6,by:"iPad")
        app.terminate()
    }

    private func removeFirstLabeledSheet() {
        showHostedPages(6,by:"iPad")
        app.buttons["Notebook pages"].tap()
        app.buttons["Options for page 1"].tap()
        app.buttons["Remove page"].tap()
        app.buttons["Remove page"].tap()
        XCTAssertTrue(app.buttons["Restore page"].waitForExistence(timeout:6))
        app.buttons["Done"].tap()
        expectStrokes(1)
        checkHostedLabels("South bank",first:false)
    }

    func testHostedRemoveFirstSheet() {
        removeFirstLabeledSheet()
        save()
        app.buttons["Back to note"].tap()
        waitForRevision(7,by:"iPad")
        app.terminate()
    }

    func testQueueSheetRemoval() {
        removeFirstLabeledSheet()
        let send=app.buttons["Save to workspace"]
        XCTAssertTrue(send.wait(for:\.isEnabled,toEqual:true,timeout:12))
        send.tap()
        let retry=app.buttons["Retry save"]
        XCTAssertTrue(retry.waitForExistence(timeout:15))
        app.terminate()
        app.launchResumingNote()
        expectStrokes(1)
        XCTAssertTrue(retry.waitForExistence(timeout:12))
        XCTAssertEqual(app.buttons["Notebook pages"].value as? String,"Page 1 of 1")
        checkHostedLabels("South bank",first:false)
        app.terminate()
    }

    func testRecoverSheetRemoval() {
        expectStrokes(1)
        app.buttons["Back to note"].tap()
        waitForRevision(7,by:"iPad")
        XCTAssertFalse(app.buttons["Retry save"].exists)
        app.buttons["Write"].tap()
        expectStrokes(1)
        XCTAssertEqual(app.buttons["Notebook pages"].value as? String,"Page 1 of 1")
        checkHostedLabels("South bank",first:false)
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    func testHostedRestoreFirstSheet() {
        waitForText(first+second+third+last)
        waitForRevision(8,by:"iPhone")
        app.buttons["Write"].tap()
        expectStrokes(1)
        checkHostedLabels("South bank 40",first:false)
        app.buttons["Notebook pages"].tap()
        app.buttons["Restore page"].tap()
        app.buttons["Done"].tap()
        openSheet(1,strokes:2)
        checkHostedLabels("South bank 40",first:true)
        save()
        app.buttons["Back to note"].tap()
        waitForRevision(9,by:"iPhone")
        app.terminate()
    }

    func testHostedReadRestoredSheets() {
        showHostedPages(9,by:"iPhone")
        checkHostedLabels("South bank 40",first:true)
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    private func openSheet(_ number:Int, strokes:Int) {
        let pages = app.buttons["Notebook pages"]
        if !pages.exists { app.buttons["Write"].tap() }
        XCTAssertTrue(pages.waitForExistence(timeout:8))
        let label = "Page \(number) of 2"
        if pages.value as? String != label {
            app.buttons["Paper and options"].tap()
            app.buttons[number == 1 ? "Previous page" : "Next page"].tap()
        }
        expectStrokes(strokes)
        XCTAssertEqual(pages.value as? String,label)
    }

    private func addLine(_ y:CGFloat, to page:Int, strokes:Int, offline:Bool = false) {
        openSheet(page,strokes:strokes)
        if app.buttons["Draw with finger"].value as? String != "On" { app.buttons["Draw with finger"].tap() }
        app.buttons["Pen"].tap()
        mark(y)
        expectStrokes(strokes+1)
        if offline {
            let button = app.buttons["Save to workspace"]
            XCTAssertTrue(button.waitForExistence(timeout:5))
            XCTAssertTrue(button.wait(for:\.isEnabled,toEqual:true,timeout:12))
            button.tap()
            XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:15))
            app.terminate()
            app.launchResumingNote()
            expectStrokes(strokes+1)
            XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:12))
        } else { save() }
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    func testReadTwoSheetsBeforeOutage() {
        waitForText(first+second)
        waitForRevision(2,by:"iPad")
        openSheet(1,strokes:2)
        openSheet(2,strokes:1)
        app.buttons["Back to note"].tap()
        app.terminate()
    }

    func testQueueSecondSheet() {
        waitForText(first+second)
        addLine(0.6,to:2,strokes:1,offline:true)
    }

    func testEditFirstSheet() {
        waitForText(first+second)
        waitForRevision(2,by:"iPad")
        addLine(0.12,to:1,strokes:2)
    }

    func testReopenMergedPages() {
        waitForText(first+second)
        waitForRevision(4,by:"iPhone")
        openSheet(2,strokes:2)
        openSheet(1,strokes:3)
        app.buttons["Back to note"].tap()
        XCTAssertFalse(app.buttons["Review"].exists)
        app.terminate()
    }

    func testQueueCompetingPage() {
        waitForText(first+second)
        addLine(0.35,to:1,strokes:3,offline:true)
    }

    func testCompeteWithPhone() {
        waitForText(first+second)
        waitForRevision(4,by:"iPhone")
        addLine(0.74,to:1,strokes:3)
    }

    func testKeepOtherDrawingAsCopy() {
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout:25))
        review.tap()
        XCTAssertTrue(app.navigationBars["Review changes"].waitForExistence(timeout:8))
        let copy = app.buttons["Keep proposal as a new note"]
        // Form materializes the choices only once the page previews have scrolled past.
        for _ in 0..<10 {
            if copy.exists && copy.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(copy.exists && copy.isHittable)
        XCTAssertTrue(app.buttons["Use proposed version"].exists)
        XCTAssertFalse(app.buttons["Combine edits"].exists)
        copy.tap()
        waitForText(first+second)
        waitForRevision(1,by:"iPhone")
        XCTAssertFalse(review.exists)
        app.terminate()
    }

    func testEditDrawingCopy() {
        waitForText(first+second)
        waitForRevision(1,by:"iPhone")
        openSheet(2,strokes:2)
        addLine(0.2,to:1,strokes:4)
    }

    func testEditOriginalAfterCopy() {
        waitForText(first+second)
        waitForRevision(5,by:"iPad")
        openSheet(1,strokes:4)
        addLine(0.15,to:2,strokes:2)
    }

    func testReopenIndependentCopy() {
        waitForText(first+second)
        waitForRevision(2,by:"iPhone")
        openSheet(1,strokes:5)
        openSheet(2,strokes:2)
        app.terminate()
    }

    func testReopenIndependentOriginal() {
        waitForText(first+second)
        waitForRevision(6,by:"iPad")
        openSheet(1,strokes:4)
        openSheet(2,strokes:3)
        app.terminate()
    }

    func testAttachHandwrittenPages() {
        waitForText(first+second+third+last)
        app.buttons["Write"].tap()
        expectStrokes(0)
        app.buttons["Draw with finger"].tap()
        mark(0.24)
        expectStrokes(1)
        app.buttons["Highlighter"].tap()
        mark(0.5)
        expectStrokes(2)
        app.buttons["Add page"].tap()
        expectStrokes(0)
        app.buttons["Paper and options"].tap()
        app.buttons["Paper"].tap()
        app.buttons["Grid"].tap()
        app.buttons["Pen"].tap()
        mark(0.32)
        expectStrokes(1)
        save()
        app.terminate()
        app.launchResumingNote()
        expectStrokes(1)
        app.buttons["Paper and options"].tap()
        app.buttons["Previous page"].tap()
        expectStrokes(2)
    }

    func testReadHandwritingOnPhone() {
        waitForText(first+second+third+last+" Look upstream. Ink checked.")
        app.buttons["Write"].tap()
        expectStrokes(2)
        app.buttons["Paper and options"].tap()
        app.buttons["Next page"].tap()
        expectStrokes(1)
        app.terminate()
        app.launchResumingNote()
        expectStrokes(1)
    }

    func testReviseOriginalPenStroke() {
        if !editor.exists { XCTAssertTrue(app.buttons["Back to note"].waitForExistence(timeout:12)); app.buttons["Back to note"].tap() }
        waitForText(first+second+third+last+" Look upstream. Ink checked.")
        app.buttons["Write"].tap()
        expectStrokes(2)
        app.buttons["Draw with finger"].tap()
        app.buttons["Eraser"].tap()
        mark(0.24)
        expectStrokes(1)
        app.buttons["Undo"].tap()
        expectStrokes(2)
        app.buttons["Redo"].tap()
        expectStrokes(1)
        save()
        app.terminate()
        app.launchResumingNote()
        expectStrokes(1)
    }

    func testReopenEditedDrawing() {
        waitForText(first+second+third+last+" Look upstream. Ink checked.")
        XCTAssertTrue(app.staticTexts["Revision 8 · iPad"].waitForExistence(timeout:25) ||
                      (app.descendants(matching:.any).matching(identifier:"Save status").firstMatch.label.contains("Revision 8")))
        app.buttons["Write"].tap()
        expectStrokes(1)
        XCTAssertFalse(app.buttons["Account & devices"].exists)
        XCTAssertFalse(editor.exists)
        let pages = app.buttons["Notebook pages"]
        let original = pages.value as? String
        XCTAssertTrue(original == "Page 1 of 2" || original == "Page 2 of 2")
        app.buttons["Paper and options"].tap()
        app.buttons[original == "Page 1 of 2" ? "Next page" : "Previous page"].tap()
        expectStrokes(1)
        XCTAssertNotEqual(pages.value as? String,original)
        app.buttons["Back to note"].tap()
        waitForText(first+second+third+last+" Look upstream. Ink checked.")
    }

    // The recovery runner owns the connection boundary and terminates between stages.
    func waitForRevision(_ revision:Int, by label:String) {
        let condition = NSPredicate(format:"identifier == %@ AND label == %@", "Save status", "Revision \(revision) · \(label)")
        let status = app.descendants(matching:.any).matching(condition).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout:24))
    }

    private func appendWhenDisconnected(_ addition:String) {
        waitForText(addition == second ? first : first+second)
        let start = editor.coordinate(withNormalizedOffset:CGVector(dx:0.97,dy:0))
        start.withOffset(CGVector(dx:0,dy:12)).tap()
        editor.typeText(addition)
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }
        let send = app.buttons["Save to workspace"]
        XCTAssertTrue(send.waitForExistence(timeout:6))
        send.tap()
        XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:12))
        app.terminate()
        app.launchResumingNote()
        waitForText((addition == second ? first : first+second)+addition)
        XCTAssertTrue(app.buttons["Retry save"].exists)
        app.terminate()
    }

    func testOfflinePhone() { appendWhenDisconnected(second) }

    private let nextParagraph = "The tide turned at four."
    private let correction = " It was earlier upstream."

    func testReadMigratedQueue() {
        waitForText(first+second)
        XCTAssertTrue(app.buttons["Resume save"].waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["Discard local draft"].exists)
        XCTAssertFalse(app.buttons["Sign in"].exists)
        app.terminate()
    }

    func testResumeMigratedQueue() {
        waitForText(first+second)
        let resume = app.buttons["Resume save"]
        XCTAssertTrue(resume.wait(for:\.isEnabled,toEqual:true,timeout:12))
        resume.tap()
        waitForRevision(3,by:"iPhone")
        waitForText(nextParagraph)
        app.terminate()
    }

    func testReopenMovedBlock() {
        waitForRevision(3,by:"iPhone")
        waitForText(nextParagraph)
        XCTAssertFalse(app.buttons["Review"].exists)
        app.terminate()
    }

    func testEditRemovedBlockOffline() {
        waitForText(nextParagraph)
        let start = editor.coordinate(withNormalizedOffset:CGVector(dx:0.97,dy:0))
        start.withOffset(CGVector(dx:0,dy:12)).tap()
        editor.typeText(correction)
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }
        app.buttons["Save to workspace"].tap()
        XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:10))
        app.terminate()
        app.launchResumingNote()
        waitForText(nextParagraph+correction)
        XCTAssertTrue(app.buttons["Retry save"].exists)
        app.terminate()
    }

    func testRecoverRemovedBlockAsCopy() {
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout:25))
        review.tap()
        XCTAssertTrue(app.staticTexts["The original text was removed."].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts[nextParagraph+correction].exists)
        XCTAssertFalse(app.buttons["Use proposed version"].exists)
        XCTAssertFalse(app.buttons["Combine edits"].exists)
        let copy = app.buttons["Keep proposal as a new note"]
        for _ in 0..<4 where !copy.isHittable { app.swipeUp() }
        copy.tap()
        waitForText(nextParagraph+correction)
        waitForRevision(1,by:"iPhone")
        XCTAssertFalse(review.exists)
        app.terminate()
        app.launchResumingNote()
        waitForText(nextParagraph+correction)
        app.terminate()
    }

    #if CARRY_RECOVERY
    func testPendingTextAfterUpgrade() {
        waitForText(first+second)
        XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["Sign in"].exists)
        XCTAssertFalse(app.buttons["Resume save"].exists)
        app.terminate()
    }
    func testInkIsEditableAfterUpgrade() {
        waitForText(first+second)
        waitForRevision(4,by:"iPad")
        app.buttons["Write"].tap()
        expectStrokes(2)
        lassoOriginalStroke(top:0.24,expected:2)
        XCTAssertTrue(app.buttons["Undo"].wait(for:\.isEnabled,toEqual:true,timeout:8))
        app.buttons["Undo"].tap()
        expectStrokes(2)
        XCTAssertTrue(app.buttons["Redo"].wait(for:\.isEnabled,toEqual:true,timeout:8))
        app.terminate()
    }
    #endif

    func testRecoveredPhone() {
        waitForText(first+second)
        waitForRevision(2,by:"iPhone")
        XCTAssertTrue(app.buttons["Refresh"].exists)
        app.terminate()
    }

    func testQueueInk() throws {
        try signIn()
        waitForText(first+second)
        app.buttons["Write"].tap()
        expectStrokes(0)
        if app.buttons["Draw with finger"].value as? String != "On" { app.buttons["Draw with finger"].tap() }
        app.buttons["Pen"].tap()
        mark(0.24)
        expectStrokes(1)
        app.buttons["Save to workspace"].tap()
        XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:14))
        mark(0.50)
        expectStrokes(2)
        app.terminate()
    }

    func testRelaunchWaitingForInk() {
        expectStrokes(2)
        let retry = app.buttons["Retry save"]
        XCTAssertTrue(retry.waitForExistence(timeout:10))
        let enabled = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == TRUE"),object:retry)
        XCTAssertEqual(XCTWaiter.wait(for:[enabled],timeout:12),.completed)
        app.terminate()
    }

    func testSaveRemainingInk() {
        expectStrokes(2)
        XCTAssertTrue(app.buttons["Save to workspace"].waitForExistence(timeout:18))
        XCTAssertFalse(app.buttons["Retry save"].exists)
        expectStrokes(2)
        save()
        app.terminate()
        app.launchResumingNote()
        expectStrokes(2)
        app.buttons["Back to note"].tap()
        waitForRevision(4,by:"iPad")
        app.terminate()
    }

    private let alternative = " Two swans arrived."
    func testOfflineConflict() { appendWhenDisconnected(alternative) }

    func testReviewRecoveredConflict() {
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout:24))
        review.tap()
        XCTAssertTrue(app.staticTexts[first+second+third+last].waitForExistence(timeout:6))
        let proposed = app.staticTexts[first+second+alternative]
        for _ in 0..<4 where !proposed.isHittable { app.swipeUp() }
        XCTAssertTrue(proposed.exists)
        let merge = app.buttons["Combine edits"]
        for _ in 0..<4 where !merge.isHittable { app.swipeUp() }
        merge.tap()
        let confirm = app.buttons["Save combined version"]
        for _ in 0..<3 where !confirm.isHittable { app.swipeUp() }
        confirm.tap()
        waitForText(first+second+third+last+"\n\n"+first+second+alternative)
        waitForRevision(7,by:"iPhone")
        XCTAssertFalse(review.exists)
        app.terminate()
    }

    func testReopenRecoveredNote() {
        waitForText(first+second+third+last+"\n\n"+first+second+alternative)
        waitForRevision(7,by:"iPhone")
        XCTAssertFalse(app.buttons["Review"].exists)
        app.buttons["Write"].tap()
        expectStrokes(2)
        app.buttons["Back to note"].tap()
        app.buttons["Note options"].tap()
        app.buttons["History"].tap()
        let expected = first+second+third+last+"\n\n"+first+second+alternative
        let version = app.staticTexts.matching(NSPredicate(format:"label == %@", expected)).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout:8))
        app.terminate()
    }

    var documentParagraphs:XCUIElementQuery {
        app.textViews.matching(NSPredicate(format:"identifier BEGINSWITH 'Paragraph '"))
    }
    private func input(_ label:String) -> XCUIElement {
        app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",label)).firstMatch
    }
    private func document(_ revision:Int,_ author:String) {
        waitForText(first+second)
        waitForRevision(revision,by:author)
        app.buttons["View full document"].tap()
        XCTAssertTrue(app.buttons["Insert section"].waitForExistence(timeout:7))
    }
    func testEditMixedParagraph() {
        document(3,"Web")
        let secondParagraph=documentParagraphs.element(boundBy:1)
        XCTAssertTrue(secondParagraph.waitForExistence(timeout:8))
        XCTAssertEqual(secondParagraph.value as? String,"Counted 40 responses at noon.")
        secondParagraph.coordinate(withNormalizedOffset:CGVector(dx:0.98,dy:0.80)).tap()
        secondParagraph.typeText(" West.")
        XCTAssertEqual(secondParagraph.value as? String,"Counted 40 responses at noon. West.")
        app.buttons["Back to note"].tap()
        save()
        waitForRevision(4,by:"iPhone")
        app.buttons["Note options"].tap()
        app.buttons["Organize note"].tap()
        let field=app.textFields["Tags separated by commas"]
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.tap()
        field.typeText("rivers, counts")
        let pin=app.switches["Pin note"]
        XCTAssertTrue(pin.waitForExistence(timeout:5))
        if pin.value as? String != "1" {pin.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.5)).tap()}
        XCTAssertEqual(pin.value as? String,"1")
        let done=app.buttons["Save organization"]
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout:15))
        waitForRevision(4,by:"iPhone")
        app.terminate()
    }
    func testMixedTabletChecksAndMoves() {
        document(5,"iPhone")
        let secondParagraph=documentParagraphs.element(boundBy:1)
        XCTAssertTrue(secondParagraph.waitForExistence(timeout:6))
        XCTAssertEqual(secondParagraph.value as? String,"Counted 40 responses at noon. West.")
        XCTAssertEqual(input("Row 2, column 2").value as? String,"47")
        XCTAssertEqual(input("List item 1").value as? String,"East bank at noon")
        app.buttons["Section 2 options"].tap()
        app.buttons["Move down"].tap()
        app.buttons["Back to note"].tap()
        save()
        waitForRevision(6,by:"iPad")
        app.buttons["Write"].tap()
        expectStrokes(1)
        app.buttons["Paper and options"].tap()
        app.buttons["Previous page"].tap()
        expectStrokes(2)
        app.buttons["Back to note"].tap()
        app.terminate()
    }
    func testRestoredMixedDocument() {
        document(8,"Web")
        XCTAssertTrue(input("Row 2, column 2").waitForExistence(timeout:5))
        XCTAssertEqual(input("Row 2, column 2").value as? String,"40")
        XCTAssertEqual(input("List item 1").value as? String,"East bank")
        XCTAssertEqual(documentParagraphs.element(boundBy:1).value as? String,"Counted 40 responses at noon.")
        app.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Restored from revision 3"].waitForExistence(timeout:8))
        app.buttons["Close"].tap()
        let link=app.descendants(matching:.any)["Read attachment readings.csv"].firstMatch
        for _ in 0..<6 {
            if link.exists && link.isHittable {break}
            app.swipeUp()
        }
        XCTAssertTrue(link.waitForExistence(timeout:6))
        link.tap()
        let verify=app.buttons["Verify original"].firstMatch
        XCTAssertTrue(verify.waitForExistence(timeout:10))
        verify.tap()
        XCTAssertTrue(app.staticTexts["Verified original · Revision 1"].waitForExistence(timeout:10))
        app.buttons["Back from source"].tap()
        app.buttons["Back to note"].tap()
        waitForRevision(8,by:"Web")
        app.terminate()
    }

    func testCitedVersions() throws {
        try signIn()
        document(3,"Web")
        XCTAssertTrue(input("Row 2, column 2").waitForExistence(timeout:5))
        XCTAssertEqual(input("Row 2, column 2").value as? String,"40")
        XCTAssertEqual(documentParagraphs.element(boundBy:1).value as? String,"Counted 40 responses at noon.")
        app.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Restored from revision 1"].waitForExistence(timeout:10))
        func reveal(_ item:XCUIElement) {
            for _ in 0..<8 {
                if item.exists && item.isHittable {return}
                let form=app.collectionViews.firstMatch
                if form.exists {form.swipeUp(velocity:.slow)} else {app.swipeUp(velocity:.slow)}
            }
            XCTAssertTrue(item.exists && item.isHittable)
        }
        let paste=app.staticTexts["Check each entry."].firstMatch
        reveal(paste)
        reveal(app.staticTexts["38"].firstMatch)
        let compare=app.buttons["Compare revision 2"].firstMatch
        reveal(compare)
        compare.tap()
        reveal(app.staticTexts["Current revision 3"].firstMatch)
        let original=app.buttons["Compare revision 1"].firstMatch
        reveal(original)
        original.tap()
        XCTAssertTrue(original.waitForExistence(timeout:4))
        XCTAssertEqual(original.label,"Hide comparison")
        app.buttons["Close"].tap()
        app.buttons["Back to note"].tap()
        waitForRevision(3,by:"Web")
        app.terminate()
    }

    private func openDecisions() {
        waitForText(first)
        let inbox=app.buttons["Review & alerts"].firstMatch
        if !inbox.exists || !inbox.isHittable {app.buttons["Note options"].firstMatch.tap()}
        XCTAssertTrue(inbox.waitForExistence(timeout:8))
        inbox.tap()
        XCTAssertTrue(app.segmentedControls.buttons["Alerts"].waitForExistence(timeout:12))
    }
    private func chooseDecision(_ name:String) {
        let option=app.buttons[name].firstMatch
        for _ in 0..<3 {
            if option.waitForExistence(timeout:1.5) && option.isHittable {break}
            app.swipeUp()
        }
        XCTAssertTrue(option.wait(for:\.isEnabled,toEqual:true,timeout:10))
        option.tap()
    }

    func sharingElement(_ element:XCUIElement) -> XCUIElement {
        for _ in 0..<6 {
            if element.waitForExistence(timeout:1.5) && element.isHittable {break}
            app.swipeUp(velocity:.slow)
        }
        XCTAssertTrue(element.exists && element.isHittable)
        return element
    }
    func chooseTaskNote(_ title:String,file:StaticString=#filePath,line:UInt=#line) {
        // SwiftUI exposes the row title as static text and the trailing
        // value as a menu on compact phones. Tap within that form row.
        let related=app.cells.containing(.any,identifier:"Related note").firstMatch
        app.revealRow(related,file:file,line:line)
        let choice=related.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@ OR value == %@",title,title)).firstMatch
        if !choice.exists {
            related.coordinate(withNormalizedOffset:CGVector(dx:0.86,dy:0.5)).tap()
            let item=app.buttons[title].firstMatch
            XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:12),file:file,line:line)
            item.tap()
        }
        XCTAssertTrue(choice.waitForExistence(timeout:12),file:file,line:line)
        app.revealRow(app.buttons["Add project task"].firstMatch,file:file,line:line)
    }
    func sharingButton(_ label:String) {
        let control=sharingElement(app.buttons[label].firstMatch)
        XCTAssertTrue(control.wait(for:\.isEnabled,toEqual:true,timeout:8))
        control.tap()
    }
    private func myInvitations() {
        waitForText(first)
        let entry=app.buttons["Sharing"].firstMatch
        if !entry.exists || !entry.isHittable {app.buttons["Note options"].firstMatch.tap()}
        XCTAssertTrue(entry.waitForExistence(timeout:7))
        entry.tap()
        XCTAssertTrue(app.segmentedControls.buttons["Received"].waitForExistence(timeout:10))
    }
    private func acceptSharedWork() throws {
        try signIn()
        myInvitations()
        sharingButton("Accept")
        sharingButton("Confirm accept")
        sharingButton("Open shared work")
    }
    func testCommentOnSharedNote() throws {
        try acceptSharedWork()
        sharingButton("Use full paragraph")
        let field=app.descendants(matching:.any).matching(identifier:"Discussion question").firstMatch
        let box=sharingElement(field)
        box.tap()
        box.typeText("When exactly?")
        sharingButton("Attach question")
        _=sharingElement(app.staticTexts["When exactly?"].firstMatch)
        XCTAssertFalse(app.buttons["Edit paragraph"].exists)
        XCTAssertFalse(app.buttons["Resolve question"].exists)
        app.terminate()
    }
    func testReadSharedNote() throws {
        try acceptSharedWork()
        _=sharingElement(app.staticTexts["The first reading was clear at noon."].firstMatch)
        _=sharingElement(app.staticTexts["When exactly?"].firstMatch)
        _=sharingElement(app.staticTexts["Just after noon."].firstMatch)
        XCTAssertFalse(app.buttons["Edit paragraph"].exists)
        XCTAssertFalse(app.buttons["Use full paragraph"].exists)
        XCTAssertFalse(app.buttons["Post reply"].exists)
        app.terminate()
    }
    func testLostAccessToNote() {
        myInvitations()
        _=sharingElement(app.staticTexts.matching(NSPredicate(format:"label CONTAINS[c] 'withdrawn'")).firstMatch)
        XCTAssertFalse(app.buttons["Open shared work"].exists)
        XCTAssertFalse(app.staticTexts["The first reading was clear at noon."].exists)
        XCTAssertFalse(app.staticTexts["When exactly?"].exists)
        app.terminate()
    }

    private var sunrise:String {"§3.2 Samples at sunrise"}
    private var analysis:String {"§3.3 Analysis"}
    func openFilesAndSources() {
        let menu=app.buttons["Note options"].firstMatch
        let files=app.buttons["Files & sources"].firstMatch
        // A cold sync can finish while the menu is opening. Wait for the
        // action itself and never scroll the editor under a disappearing menu.
        if !files.exists || !files.isHittable {
            _=app.progressIndicators.firstMatch.waitForNonExistence(timeout:14)
            menu.tap()
            if !files.wait(for:\.isHittable,toEqual:true,timeout:7),
               !app.buttons["Work sessions"].exists,menu.exists,menu.isHittable {menu.tap()}
        }
        XCTAssertTrue(files.wait(for:\.isHittable,toEqual:true,timeout:12))
        files.tap()
        XCTAssertTrue(app.buttons["Import file"].firstMatch.waitForExistence(timeout:15))
    }
    func navigationMenu(_ name:String) {
        let item=app.buttons[name].firstMatch
        if !item.exists || !item.isHittable {app.buttons["Note options"].firstMatch.tap()}
        sharingButton(name)
    }
    private func followPlace(_ words:String) {
        waitForText(first)
        navigationMenu("Saved places")
        let row=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Read the field sheet'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:6))
        row.tap()
        for label in [words,"Compare two counts","Which measurements?","Responses.csv","West","Checking measurements","Read the field sheet"] {
            let found=app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",label)).firstMatch
            for _ in 0..<3 {
                if found.waitForExistence(timeout:2) {break}
                app.swipeUp(velocity:.slow)
            }
            XCTAssertTrue(found.exists,"Saved context missing "+label)
        }
        sharingButton("Follow on this device")
        XCTAssertTrue(app.buttons["Back to note"].waitForExistence(timeout:8))
        let field=documentParagraphs.matching(NSPredicate(format:"value == %@",words)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:8) && field.isHittable)
    }
    func testKeepSectionOpen() throws {
        try signIn()
        followPlace(sunrise)
        let paragraph=documentParagraphs.element(boundBy:1)
        XCTAssertEqual(paragraph.value as? String,sunrise)
        paragraph.coordinate(withNormalizedOffset:CGVector(dx:0.99,dy:0.8)).tap()
        paragraph.typeText(" Private")
        XCTAssertEqual(paragraph.value as? String,sunrise+" Private")
        let y=paragraph.frame.minY
        try barrier("changing")
        XCTAssertEqual(paragraph.value as? String,sunrise+" Private")
        XCTAssertEqual(paragraph.frame.minY,y,accuracy:4)
        paragraph.typeText(" note")
        XCTAssertEqual(paragraph.value as? String,sunrise+" Private note")
        XCTAssertEqual(documentParagraphs.element(boundBy:2).value as? String,analysis)
        app.terminate()
    }
    func testReopenPrivateSection() {
        let second=documentParagraphs.element(boundBy:1)
        XCTAssertTrue(second.waitForExistence(timeout:12))
        XCTAssertEqual(second.value as? String,sunrise+" Private note")
        XCTAssertTrue(app.buttons["Save to workspace"].exists)
        app.terminate()
    }
    func testPreparePortableCopy() throws {
        try signIn()
        waitForText(first)
        navigationMenu("Import & export")
        sharingButton("Transfers")
        sharingButton("Review Riverside notes.pdf")
        sharingButton("Show PDF preview")
        sharingButton("Read full screen")
        let visible=app.navigationBars["Submission preview"].firstMatch.waitForExistence(timeout:8)
        if !visible {add(XCTAttachment(screenshot:app.screenshot()))}
        XCTAssertTrue(visible)
        app.buttons["Done"].firstMatch.tap()
        sharingButton("Save PDF to Files")
        let save=app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout:10))
        let cancel=app.buttons["Cancel"].firstMatch
        if cancel.exists {cancel.tap()}
        else {
            let toolbar=app.navigationBars.containing(.button,identifier:"Save").firstMatch
            XCTAssertTrue(toolbar.exists)
            toolbar.swipeDown(velocity:.fast)
        }
        XCTAssertTrue(save.waitForNonExistence(timeout:8))
        let cancelled=app.staticTexts["Save cancelled. You can try again."].firstMatch
        for _ in 0..<4 where !cancelled.isHittable {app.swipeDown(velocity:.slow)}
        XCTAssertTrue(cancelled.waitForExistence(timeout:8))
        sharingButton("Export")
        let format=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Format'")).firstMatch
        sharingElement(format).tap()
        sharingButton("Editable ZIP")
        sharingButton("Review editable copy")
        XCTAssertTrue(app.buttons["Save ZIP to Files"].firstMatch.waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label ENDSWITH '.zip'")).firstMatch.exists)
        app.terminate()
    }
    // The runner uses a dedicated, signed-out simulator. Save only to its local Files provider.
    func testRestoreFromFiles() throws {
        try signIn()
        waitForText(first)
        let name=try XCTUnwrap(title.value as? String)
        XCTAssertNotNil(name.range(of:"^Estuary [a-f0-9]{8}$",options:.regularExpression))
        navigationMenu("Import & export")
        sharingButton("Export")
        let format=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Format'")).firstMatch
        sharingElement(format).tap()
        sharingButton("Editable ZIP")
        sharingButton("Review editable copy")
        let export=app.buttons["Save ZIP to Files"].firstMatch
        for _ in 0..<4 where !export.isHittable {
            if !export.waitForExistence(timeout:2) || !export.isHittable {app.swipeUp(velocity:.slow)}
        }
        if !export.isHittable {add(XCTAttachment(screenshot:app.screenshot()))}
        XCTAssertTrue(export.exists && export.isHittable && export.isEnabled)
        export.tap()
        let save=app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout:10))
        let local=UIDevice.current.userInterfaceIdiom == .phone ? "On My iPhone":"On My iPad"
        let destination=app.descendants(matching:.any).matching(NSPredicate(format:"label == %@ OR identifier == %@",local,local)).firstMatch
        guard destination.waitForExistence(timeout:5) else {
            add(XCTAttachment(screenshot:app.screenshot()))
            return XCTFail("Select an isolated local Files location before saving")
        }
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout:10))
        let status=app.staticTexts["Copy saved to Files"].firstMatch
        for _ in 0..<4 where !status.isHittable {
            if !status.waitForExistence(timeout:2) || !status.isHittable {app.swipeUp(velocity:.slow)}
        }
        if !status.isHittable {add(XCTAttachment(screenshot:app.screenshot()))}
        XCTAssertTrue(status.exists && status.isHittable)
        sharingButton("Remove temporary copy")
        XCTAssertTrue(app.staticTexts["No transfers to finish."].firstMatch.waitForExistence(timeout:10))
        sharingButton("Import")
        sharingButton("Choose files")
        // The iPad sidebar keeps an obscured note with the same title in the accessibility tree.
        let predicate=NSPredicate(format:"identifier BEGINSWITH %@ OR label BEGINSWITH %@",name+".zip",name+".zip")
        let file=app.cells.matching(predicate).firstMatch
        guard file.waitForExistence(timeout:10),file.wait(for:\.isHittable,toEqual:true,timeout:5) else {
            add(XCTAttachment(screenshot:app.screenshot()))
            return XCTFail("The saved ZIP must be visible in Files")
        }
        file.tap()
        let accept=app.buttons["Open"].firstMatch
        if accept.waitForExistence(timeout:3) && accept.isEnabled {accept.tap()}
        let incoming=app.textFields["New project name"].firstMatch
        XCTAssertTrue(sharingElement(incoming).exists)
        XCTAssertEqual(incoming.value as? String,name)
        sharingButton("Review import")
        sharingButton("Import as new project")
        XCTAssertTrue(app.navigationBars["Import & export"].firstMatch.waitForNonExistence(timeout:15))
        waitForText(first)
        app.terminate()
        app.launchResumingNote()
        waitForText(first)
        app.terminate()
    }
    func testConfirmPortableCopy() throws {
        try signIn()
        waitForText(first)
        navigationMenu("Import & export")
        sharingButton("Transfers")
        sharingButton("Review Restored fieldwork")
        sharingButton("Review import")
        sharingButton("Import as new project")
        XCTAssertTrue(app.navigationBars["Import & export"].firstMatch.waitForNonExistence(timeout:10))
        waitForText(first)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS 'Restored fieldwork'")).firstMatch.waitForExistence(timeout:8))
        app.terminate()
    }
    func testRequestSession() throws {
        try signIn()
        waitForText(first)
        navigationMenu("Work sessions")
        sharingButton("New session")
        let picker=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Brief'")).firstMatch
        sharingElement(picker).tap()
        let file=app.buttons.matching(NSPredicate(format:"label CONTAINS 'River survey.md'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout:6))
        file.tap()
        let goal=app.descendants(matching:.any).matching(identifier:"Session goal").firstMatch
        sharingElement(goal).tap()
        goal.typeText("Draft the stream comparison")
        sharingButton("Request preparation")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Waiting for a worker'")).firstMatch.waitForExistence(timeout:9))
        app.terminate()
    }
    func testReviewSession() throws {
        try signIn()
        openDecisions()
        sharingButton("Session Draft the stream comparison")
        for label in ["Suggested deadline · 2037-03-18","Report due 18 March 2037.","Compare silt at the two bends"] {
            let item=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",label)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout:8) || sharingElement(item).exists)
        }
        sharingButton("Keep plan")
        let undo=app.buttons["Return to review"].firstMatch
        if !undo.waitForExistence(timeout:4) {
            for _ in 0..<4 where !undo.isHittable {app.swipeDown(velocity:.slow)}
        }
        XCTAssertTrue(undo.waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Kept the session plan'")).firstMatch.waitForExistence(timeout:6))
        app.terminate()
    }
    func testFollowNewPlace() throws {
        try signIn()
        followPlace(analysis)
        app.buttons["Back to note"].tap()
        waitForText(first)
        app.terminate()
    }
    func testCaptureWhileOffline() throws {
        waitForText(first)
        navigationMenu("Quick capture")
        let field=app.descendants(matching:.any).matching(identifier:"Capture text").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:6))
        field.tap()
        field.typeText("Blue river delta")
        sharingButton("Save unfiled")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Waiting for sync'")).firstMatch.waitForExistence(timeout:8)
            || app.buttons.matching(NSPredicate(format:"label CONTAINS 'Waiting for sync'")).firstMatch.exists)
        app.terminate()
    }
    func testReopenCapture() {
        waitForText(first)
        navigationMenu("Quick capture")
        let item=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Blue river delta' AND label CONTAINS 'Synced'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:20))
        sharingElement(item).tap()
        XCTAssertTrue(app.staticTexts["Blue river delta"].firstMatch.waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["File in project"].exists)
        app.terminate()
    }
    func testDeferEvidence() throws {
        try signIn()
        openDecisions()
        chooseDecision("Decision Cited value changed")
        XCTAssertTrue(app.staticTexts["As cited · 101 · 40"].firstMatch.waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["Current · 102 · 38"].firstMatch.waitForExistence(timeout:8))
        chooseDecision("Defer")
        XCTAssertTrue(app.buttons["Defer"].waitForNonExistence(timeout:12))
        XCTAssertTrue(app.staticTexts["Deferred for review"].firstMatch.waitForExistence(timeout:8))
        app.terminate()
    }

    func testReceiveEvidenceFromiPhone() throws {
        try signIn()
        testReopenCorrectedEvidence()
    }

    func testReopenCorrectedEvidence() {
        waitForText(first)
        waitForRevision(3,by:"iPhone")
        app.buttons["View full document"].tap()
        let edited=documentParagraphs.element(boundBy:1)
        XCTAssertTrue(edited.waitForExistence(timeout:8))
        XCTAssertEqual(edited.value as? String,"Counted 38 responses at noon.")
        app.terminate()
    }

    func testOpenEvidenceWarning() throws {
        try signIn()
        openDecisions()
        chooseDecision("Decision Recheck the water reading")
        XCTAssertTrue(app.staticTexts["Compare the measurement time."].waitForExistence(timeout:8))
        chooseDecision("Mark read")
        XCTAssertTrue(app.buttons["Mark read"].waitForNonExistence(timeout:12))
        chooseDecision("Archive alert")
        XCTAssertTrue(app.buttons["Archive alert"].waitForNonExistence(timeout:12))
        app.terminate()
    }

    func testWarningReceipt() {
        openDecisions()
        app.segmentedControls.buttons["Archive"].tap()
        chooseDecision("Decision Recheck the water reading")
        let complete=app.staticTexts["Completed · Proposal 1"]
        XCTAssertTrue(complete.waitForExistence(timeout:20))
        let label=app.staticTexts["Acknowledged evidence warning"]
        if !label.isHittable {app.swipeUp()}
        XCTAssertTrue(label.waitForExistence(timeout:6))
        XCTAssertEqual(app.staticTexts.matching(identifier:"Acknowledged evidence warning").count,1)
        XCTAssertFalse(app.buttons["Acknowledge warning"].exists)
        app.terminate()
    }

    func testApproveParagraph() throws {
        try signIn()
        openDecisions()
        chooseDecision("Decision Describe the bank")
        XCTAssertTrue(app.staticTexts[first].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts[first+second].waitForExistence(timeout:8))
        chooseDecision("Approve this version")
        XCTAssertTrue(app.buttons["Apply approved edit"].waitForExistence(timeout:15))
        app.terminate()
    }

    func testWithdrawalReceipt() {
        openDecisions()
        app.segmentedControls.buttons["Results"].tap()
        chooseDecision("Decision Describe the bank")
        XCTAssertTrue(app.staticTexts["Withdrawn · Proposal 1"].waitForExistence(timeout:14))
        let reason=app.staticTexts["Cancelled before any change was applied."]
        if !reason.waitForExistence(timeout:3) {
            app.staticTexts["Withdrawn · Proposal 1"].swipeUp()
        }
        XCTAssertTrue(reason.waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["Apply approved edit"].exists)
        app.terminate()
    }

    func testReopenFinal() {
        waitForText(first+second+third+last)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        XCTAssertTrue(app.buttons["Refresh"].exists)
    }
}

// Extra stages run in the same two Apple workspaces after the first app exits.
// Each launch must recover its own pending change without reseeding the notebook.
extension HandoffTests {
    private func typeAtEnd(_ field:XCUIElement,_ value:String) {
        XCTAssertTrue(field.waitForExistence(timeout:8))
        field.coordinate(withNormalizedOffset:CGVector(dx:0.98,dy:0.05)).tap()
        field.typeText(value)
        if app.buttons["Done"].exists {app.buttons["Done"].firstMatch.tap()}
    }

    private func replaceEntry(_ control:XCUIElement,old:String,new:String) {
        XCTAssertTrue(control.waitForExistence(timeout:8))
        XCTAssertEqual(control.value as? String,old)
        control.coordinate(withNormalizedOffset:CGVector(dx:0.99,dy:0.48)).tap()
        control.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:old.count)+new)
        XCTAssertEqual(control.value as? String,new)
        if app.buttons["Done"].exists {app.buttons["Done"].firstMatch.tap()}
    }

    private func submitOffline() {
        let send=app.buttons["Save to workspace"]
        XCTAssertTrue(send.wait(for:\.isEnabled,toEqual:true,timeout:10))
        send.tap()
        XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:15))
    }

    func testQueueTabletText() {
        waitForText(first+second)
        waitForRevision(4,by:"iPad")
        typeAtEnd(editor,third)
        submitOffline()
        typeAtEnd(editor,last)
        waitForText(first+second+third+last)
        XCTAssertTrue(app.buttons["Retry save"].exists)
        app.terminate()
    }

    func testRecoverSubmittedText() {
        waitForText(first+second+third+last)
        XCTAssertTrue(app.buttons["Save to workspace"].waitForExistence(timeout:20))
        XCTAssertFalse(app.buttons["Retry save"].exists)
        app.terminate()
    }

    func testDeliverRemainingText() {
        waitForText(first+second+third+last)
        save()
        waitForRevision(6,by:"iPad")
        app.terminate()
    }

    func testFinishOnPhone() {
        waitForText(first+second+third)
        waitForRevision(3,by:"Web")
        typeAtEnd(editor,last)
        save()
        waitForRevision(4,by:"iPhone")
        app.terminate()
        app.launchResumingNote()
        waitForText(first+second+third+last)
        app.terminate()
    }

    func testEditVisibleLabel() {
        waitForText(first+second+third+last)
        waitForRevision(7,by:"iPad")
        app.buttons["View full document"].tap()
        let field=app.descendants(matching:.any).matching(NSPredicate(format:"value == 'South bank'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:7))
        XCTAssertFalse(app.descendants(matching:.any).matching(NSPredicate(format:"value == 'North bank'")).firstMatch.exists)
        replaceEntry(field,old:"South bank",new:"South bank 40")
        app.buttons["Back to note"].tap()
        save()
        waitForRevision(8,by:"iPhone")
        app.terminate()
    }

    func testEditMixedTable() {
        document(4,"iPhone")
        let paragraph=documentParagraphs.element(boundBy:1)
        XCTAssertTrue(paragraph.waitForExistence(timeout:8))
        XCTAssertEqual(paragraph.value as? String,"Counted 40 responses at noon. West.")
        replaceEntry(input("List item 1"),old:"East bank",new:"East bank at noon")
        replaceEntry(input("Row 2, column 2"),old:"40",new:"47")
        app.buttons["Back to note"].tap()
        save()
        waitForRevision(5,by:"iPhone")
        app.terminate()
    }

    func testCorrectEvidence() {
        openDecisions()
        chooseDecision("Decision Cited value changed")
        for text in ["As cited · 101 · 40","Current · 102 · 38","Deferred for review"] {
            XCTAssertTrue(app.staticTexts[text].firstMatch.waitForExistence(timeout:8))
        }
        chooseDecision("Edit and re-cite")
        replaceEntry(input("Replacement wording"),old:"40",new:"38")
        chooseDecision("Save and re-cite")
        XCTAssertTrue(app.staticTexts["Edited and re-cited passage"].firstMatch.waitForExistence(timeout:15))
        app.terminate()
    }

    func testSeeApprovedParagraph() {
        openDecisions()
        chooseDecision("Decision Describe the bank")
        XCTAssertTrue(app.buttons["Apply approved edit"].waitForExistence(timeout:12))
        XCTAssertTrue(app.buttons["Withdraw"].exists)
        app.terminate()
    }

    func testWithdrawWhenDisconnected() {
        openDecisions()
        chooseDecision("Decision Describe the bank")
        chooseDecision("Withdraw")
        let held=app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Withdrawal saved here.'")).firstMatch
        XCTAssertTrue(held.waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["Apply approved edit"].isEnabled)
        app.terminate()
    }

    func testRequestAndObserveCount() {
        showCounts()
        sharingButton("Cancel count")
        XCTAssertTrue(app.buttons["Simulate text count"].waitForExistence(timeout:12))
        sharingButton("Simulate text count")
        XCTAssertTrue(app.staticTexts["5 words · 28 characters"].firstMatch.waitForExistence(timeout:25))
        XCTAssertFalse(app.buttons["Cancel count"].exists)
        app.terminate()
    }

    func testQueuePrivateText() {
        waitForText(guestParagraph)
        typeAtEnd(editor," Low tide.")
        submitOffline()
        typeAtEnd(editor," A shell on the bank.")
        waitForText(guestParagraph+" Low tide. A shell on the bank.")
        app.terminate()
    }

    func testReopenOfflineWithDraft() {
        waitForText(guestParagraph+" Low tide. A shell on the bank.")
        XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["Sign in"].exists)
        app.terminate()
    }

    func testSignOutWithQueuedText() throws {
        try signIn()
        waitForText(guestParagraph+" Low tide. A shell on the bank.")
        sharingButton("Resume save")
        XCTAssertTrue(app.buttons["Retry save"].waitForExistence(timeout:15))
        signOutAndLock()
        app.terminate()
    }

    func testReauthenticatePrivateOwner() throws {
        try signIn()
        waitForText(guestParagraph+" Low tide. A shell on the bank.")
        sharingButton("Resume save")
        XCTAssertTrue(app.buttons["Save to workspace"].waitForExistence(timeout:15))
        XCTAssertFalse(app.buttons["Retry save"].exists)
        app.terminate()
    }

    func testVerifyPrivateDraft() {
        waitForText(guestParagraph+" Low tide. A shell on the bank.")
        save()
        waitForRevision(3,by:"iPhone")
        app.buttons["Write"].tap()
        expectStrokes(1)
        app.terminate()
    }

    func testReadKeptSession() {
        waitForText(first)
        navigationMenu("Work sessions")
        let session=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Draft the stream comparison'")).firstMatch
        sharingElement(session).tap()
        for text in ["Kept the session plan","Suggested deadline · 2037-03-18","Report due 18 March 2037.","Compare silt at the two bends"] {
            let item=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout:8) || sharingElement(item).exists)
        }
        sharingButton("Return to review")
        sharingButton("Open source passage")
        XCTAssertTrue(app.buttons["Link task to passage"].waitForExistence(timeout:9))
        app.terminate()
    }

    func testScheduleBrief() {
        waitForText(first)
        navigationMenu("Work sessions")
        sharingButton("New session")
        sharingElement(app.buttons.matching(NSPredicate(format:"label CONTAINS 'Brief'")).firstMatch).tap()
        sharingElement(app.buttons.matching(NSPredicate(format:"label CONTAINS 'River survey.md'")).firstMatch).tap()
        let goal=app.descendants(matching:.any).matching(identifier:"Session goal").firstMatch
        sharingElement(goal).tap()
        goal.typeText("Find a second comparison")
        sharingButton("Request preparation")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Waiting for a worker'")).firstMatch.waitForExistence(timeout:10))
        sharingButton("Cancel preparation")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Cancelled by you'")).firstMatch.waitForExistence(timeout:10))
        app.terminate()
    }

    func testProposeSharedParagraph() throws {
        waitForText(first)
        signOutAndLock()
        try acceptSharedWork()
        _=sharingElement(app.staticTexts["When exactly?"].firstMatch)
        let reply=sharingElement(input("Reply"))
        reply.tap()
        reply.typeText("Just after noon.")
        sharingButton("Post reply")
        XCTAssertTrue(app.staticTexts["Just after noon."].firstMatch.waitForExistence(timeout:10))
        sharingButton("Edit paragraph")
        replaceEntry(input("Proposed paragraph"),old:first,new:"The first reading was clear at noon.")
        XCTAssertTrue(app.staticTexts["Saved on this device"].firstMatch.waitForExistence(timeout:8))
        sharingButton("Keep on this device")
        XCTAssertTrue(app.buttons["Send saved edit"].firstMatch.waitForExistence(timeout:8))
        app.terminate()
    }

    func testSendSharedParagraph() {
        myInvitations()
        XCTAssertTrue(app.staticTexts["The first reading was clear at noon."].firstMatch.waitForExistence(timeout:8))
        sharingButton("Send saved edit")
        XCTAssertTrue(app.buttons["Send saved edit"].firstMatch.waitForNonExistence(timeout:12))
        sharingButton("Open shared work")
        XCTAssertTrue(app.staticTexts["The first reading was clear at noon."].firstMatch.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Reattach"].exists)
        app.terminate()
    }

    func testExportRestoredProject() {
        waitForText(first)
        navigationMenu("Import & export")
        sharingButton("Export")
        sharingElement(app.buttons.matching(NSPredicate(format:"label CONTAINS 'Format'")).firstMatch).tap()
        sharingButton("Editable ZIP")
        let earlier=sharingElement(app.switches["Include earlier revisions"].firstMatch)
        if earlier.value as? String != "1" {earlier.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.5)).tap()}
        XCTAssertEqual(earlier.value as? String,"1")
        sharingButton("Review editable copy")
        XCTAssertTrue(app.buttons["Save ZIP to Files"].firstMatch.waitForExistence(timeout:12))
        app.terminate()
    }

    func testFileTabletClip() {
        navigationMenu("Quick capture")
        let clip=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Blue river delta' AND label CONTAINS 'Synced'")).firstMatch
        sharingElement(clip).tap()
        sharingElement(app.buttons.matching(NSPredicate(format:"label CONTAINS 'File in' AND label != 'File in project'")).firstMatch).tap()
        sharingButton("Habitat study")
        sharingButton("File in project")
        waitForText("Blue river delta")
        XCTAssertEqual(title.value as? String,"Blue river delta")
        app.terminate()
    }

    func testFindTabletClip() {
        waitForText("Blue river delta")
        navigationMenu("Search workspace")
        let field=sharingElement(app.textFields["Find in workspace"].firstMatch)
        field.tap()
        field.typeText("Blue river delta")
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS 'Paragraph 1'")).firstMatch.waitForExistence(timeout:8))
        sharingButton("Project and dates")
        sharingElement(app.buttons.matching(NSPredicate(format:"label CONTAINS 'All included projects'")).firstMatch).tap()
        sharingButton("My notes")
        XCTAssertTrue(app.staticTexts["No matching items in this search."].firstMatch.waitForExistence(timeout:10))
        app.terminate()
    }
}
#endif
