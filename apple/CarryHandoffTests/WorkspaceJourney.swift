#if targetEnvironment(simulator) && !CARRY_RECOVERY
import XCTest

// Only on the two dedicated simulators with an invented hosted account.
// The brief goes through Files and the real service, without a test API.
// Sign in using testCreateOnPhone and testAppendOnTablet first.
extension HandoffTests {
    private var riverGoal:String {"Explain the change in river clarity"}
    private var riverBrief:String {"Carry River Assignment"}
    private var expectedRiverDate:String {"2027-01-06"}
    private func riverButton(_ name:String,up:Bool=true,file:StaticString=#filePath,line:UInt=#line) {
        let item=app.buttons[name].firstMatch
        if !item.wait(for:\.isHittable,toEqual:true,timeout:3) {
            app.revealRow(item,up:up,file:file,line:line)
        }
        XCTAssertTrue(item.wait(for:\.isEnabled,toEqual:true,timeout:12),file:file,line:line)
        item.tap()
    }
    private func riverToggle(_ name:String,file:StaticString=#filePath,line:UInt=#line) {
        let item=app.switches[name].firstMatch
        app.revealRow(item,file:file,line:line)
        XCTAssertTrue(item.wait(for:\.isEnabled,toEqual:true,timeout:10),file:file,line:line)
        if item.value as? String != "1" {
            // On iPad the switch element spans the form row. Its center
            // is empty space, so target the trailing control.
            item.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
                .withOffset(CGVector(dx:-25,dy:0)).tap()
        }
        let enabled=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:item)
        XCTAssertEqual(XCTWaiter.wait(for:[enabled],timeout:6),.completed,file:file,line:line)
    }
    private func riverLabel(_ text:String,file:StaticString=#filePath,line:UInt=#line) {
        let el=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch
        if !el.wait(for:\.isHittable,toEqual:true,timeout:4) {
            app.revealRow(el,file:file,line:line)
        }
        XCTAssertTrue(el.label.contains(text),file:file,line:line)
    }
    private func riverNote(expected:String?=nil) {
        // The other note and an existing blank iPad draft must both survive
        // this handoff. Select the original note explicitly from the list.
        if !editor.waitForExistence(timeout:2),app.buttons["Back to note"].firstMatch.exists {
            app.buttons["Back to note"].firstMatch.tap()
        }
        if title.waitForExistence(timeout:8),title.value as? String != "Riverside notes" {
            let row=app.buttons["Open note Riverside notes"].firstMatch
            browseAllNotes()
            XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:8))
            row.tap()
        }
        waitForText(expected ?? first+second)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        XCTAssertFalse(app.buttons["Sign in"].firstMatch.exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }
    // The two existing notes are independent. This check does not edit,
    // discard or sync a new note to make the list nonempty.
    func testBrowseNotesBeforeOpeningOnEitherDevice()throws {
        let pad=UIDevice.current.userInterfaceIdiom == .pad
        let river=app.buttons["Open note Riverside notes"].firstMatch
        let clarity=app.buttons["Open note "+fieldTitle].firstMatch
        let field=app.textFields["notes.search"].firstMatch
        let switchView=app.buttons["notes.layout"].firstMatch
        func capture(_ name:String) {
            let image=XCTAttachment(screenshot:app.screenshot())
            image.name=name
            image.lifetime = .keepAlways
            add(image)
        }
        XCTAssertTrue(editor.waitForExistence(timeout:10))
        let original=try XCTUnwrap(title.value as? String)
        let originalText=try XCTUnwrap(editor.value as? String)
        XCTAssertFalse(river.exists)
        browseAllNotes()
        XCTAssertTrue(river.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(clarity.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier:"Open note Riverside notes").count,1)
        if pad {XCTAssertTrue(app.buttons["Open note Untitled note"].firstMatch.isHittable)}
        else {XCTAssertFalse(app.buttons["Open note Untitled note"].exists)}
        XCTAssertTrue(app.buttons["New note"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Open note Copied field report"].exists)
        capture("My Notes")
        switchView.tap()
        XCTAssertTrue(clarity.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertTrue(river.isHittable)
        capture("Note gallery")
        switchView.tap()
        field.tap()
        field.typeText("heron")
        XCTAssertTrue(clarity.waitForNonExistence(timeout:5))
        XCTAssertTrue(river.isHittable)
        river.tap()
        waitForText(first+second)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        let back=app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertEqual(back.label,"My Notes")
        back.tap()
        XCTAssertTrue(field.waitForExistence(timeout:5))
        XCTAssertEqual(field.value as? String,"heron")
        XCTAssertFalse(clarity.exists)
        app.buttons["Clear search"].firstMatch.tap()
        XCTAssertTrue(clarity.wait(for:\.isHittable,toEqual:true,timeout:5))
        clarity.tap()
        XCTAssertTrue(title.waitForExistence(timeout:5))
        XCTAssertEqual(title.value as? String,fieldTitle)
        let location=app.buttons["notes.location"].firstMatch
        XCTAssertEqual(location.label,"My Notes")
        location.tap()
        XCTAssertTrue(field.waitForExistence(timeout:5))
        XCTAssertTrue(clarity.isHittable && river.isHittable)
        if !pad {app.buttons["Spaces"].tap()}
        let tools=app.buttons["Study tools"].firstMatch
        if !tools.wait(for:\.isHittable,toEqual:true,timeout:2) {app.revealRow(tools)}
        XCTAssertTrue(tools.isHittable)
        XCTAssertFalse(app.buttons["Voice answers"].firstMatch.exists)
        tools.tap()
        XCTAssertTrue(app.buttons["Voice answers"].firstMatch.waitForExistence(timeout:5))
        tools.tap()
        let files=app.buttons["Files & sharing"].firstMatch
        if !files.wait(for:\.isHittable,toEqual:true,timeout:2) {app.revealRow(files)}
        XCTAssertTrue(files.isHittable)
        files.tap()
        XCTAssertTrue(app.buttons["Quick capture"].firstMatch.waitForExistence(timeout:5))
        files.tap()
        if !pad {browseAllNotes()}
        let prior=app.buttons["Open note "+(original.isEmpty ? "Untitled note":original)].firstMatch
        XCTAssertTrue(prior.wait(for:\.isHittable,toEqual:true,timeout:6))
        prior.tap()
        XCTAssertTrue(editor.waitForExistence(timeout:6))
        XCTAssertEqual(title.value as? String,original)
        XCTAssertEqual(editor.value as? String,originalText)
        app.terminate()
    }

    func testNotesFilterAndClearOnPhone() {
        XCTAssertEqual(UIDevice.current.userInterfaceIdiom,.phone)
        let river=app.buttons["Open note Riverside notes"].firstMatch
        let field=app.textFields["notes.search"].firstMatch
        let clarity=app.buttons["Open note "+fieldTitle].firstMatch
        waitForText(first+second)
        browseAllNotes()
        field.tap()
        field.typeText("unknownsample")
        let clear=app.buttons["Clear search and filters"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout:6))
        XCTAssertFalse(river.exists)
        XCTAssertFalse(clarity.exists)
        clear.tap()
        XCTAssertTrue(river.waitForExistence(timeout:6))
        riverButton("notes.options")
        riverButton("Title")
        XCTAssertTrue(clarity.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertLessThan(clarity.frame.minY,river.frame.minY)
        riverButton("notes.options")
        riverButton("Handwriting")
        XCTAssertTrue(clear.waitForExistence(timeout:6))
        XCTAssertFalse(river.exists)
        clear.tap()
        XCTAssertTrue(river.wait(for:\.isHittable,toEqual:true,timeout:6))
        river.tap()
        waitForText(first+second)
        app.terminate()
    }

    // Run only on the dedicated tablet with the invented Riverside account.
    // Start from a saved, nonempty note so New cannot reuse any local draft.
    func testBrowseHandwritingAndReopenTheOriginalStrokes()throws {
        XCTAssertEqual(UIDevice.current.userInterfaceIdiom,.pad)
        let sample="River depth sketch"
        let drawing=app.buttons["Open note "+sample].firstMatch
        let river=app.buttons["Open note Riverside notes"].firstMatch
        func press(_ label:String,file:StaticString=#filePath,line:UInt=#line) {
            let button=app.buttons[label].firstMatch
            XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:5),file:file,line:line)
            button.tap()
        }
        waitForText(first+second)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        browseAllNotes()
        XCTAssertFalse(drawing.exists)
        press("New note")
        expectStrokes(0)
        press("Rename note")
        let dialog=app.alerts["Note title"].firstMatch
        let name=dialog.textFields.firstMatch
        XCTAssertTrue(name.wait(for:\.isHittable,toEqual:true,timeout:5))
        name.tap()
        name.typeText(sample)
        dialog.buttons["Save"].tap()
        let finger=app.buttons["Draw with finger"].firstMatch
        let enabled=finger.value as? String=="On"
        if !enabled {press("Draw with finger")}
        press("Pen")
        // Axes and a small profile, drawn with real editable PencilKit paths.
        let lines:[(CGFloat,CGFloat,CGFloat,CGFloat)]=[
            (0.17,0.13,0.17,0.47),(0.17,0.47,0.84,0.47),
            (0.18,0.43,0.32,0.34),(0.32,0.34,0.47,0.38),
            (0.47,0.38,0.62,0.19),(0.62,0.19,0.78,0.23)
        ]
        for (x,y,u,v) in lines {
            sheet.coordinate(withNormalizedOffset:CGVector(dx:x,dy:y))
                .press(forDuration:0.05,thenDragTo:sheet.coordinate(withNormalizedOffset:CGVector(dx:u,dy:v)))
        }
        expectStrokes(lines.count)
        if !enabled {press("Draw with finger")}
        press("Paper and options")
        press("My Notes")
        XCTAssertTrue(drawing.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(river.isHittable)
        press("notes.layout")
        XCTAssertTrue(drawing.wait(for:\.isHittable,toEqual:true,timeout:5))
        let gallery=XCTAttachment(screenshot:app.screenshot())
        gallery.name="Handwritten notes"
        gallery.lifetime = .keepAlways
        add(gallery)
        press("notes.options")
        press("Handwriting")
        XCTAssertTrue(river.waitForNonExistence(timeout:5))
        XCTAssertTrue(drawing.isHittable)
        drawing.tap()
        expectStrokes(lines.count)
        press("Back to note")
        XCTAssertTrue(title.waitForExistence(timeout:6))
        XCTAssertEqual(title.value as? String,sample)
        XCTAssertTrue(app.buttons["Save to workspace"].exists)
        press("Note options")
        let discard=app.buttons["Discard draft"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout:6))
        discard.tap()
        XCTAssertTrue(app.staticTexts["Discard this device’s draft?"].firstMatch.waitForExistence(timeout:5))
        press("Discard draft")
        let changed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value != %@",sample),object:title)
        XCTAssertEqual(XCTWaiter.wait(for:[changed],timeout:6),.completed)
        browseAllNotes()
        XCTAssertFalse(drawing.exists)
        XCTAssertTrue(river.wait(for:\.isHittable,toEqual:true,timeout:6))
        river.tap()
        waitForText(first+second)
        app.terminate()
    }

    private func riverInbox(expected:String?=nil) {
        riverNote(expected:expected)
        let inbox=app.buttons["Review and alerts"].firstMatch
        if inbox.exists && inbox.isHittable {inbox.tap()}
        else {
            app.typeKey(.leftArrow,modifierFlags:[])
            app.typeKey("r",modifierFlags:[.option,.command])
        }
        XCTAssertTrue(app.segmentedControls.buttons["Review"].firstMatch.waitForExistence(timeout:15))
    }
    private func savedRiverSession(goal:String?=nil,deadline:String?=nil,savedDay:String?=nil) {
        riverInbox()
        let results=app.segmentedControls.buttons["Results"].firstMatch
        XCTAssertTrue(results.wait(for:\.isHittable,toEqual:true,timeout:14))
        results.tap()
        let row=app.buttons["Session "+(goal ?? riverGoal)].firstMatch
        if !row.waitForExistence(timeout:6) {riverButton("Refresh decisions")}
        XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:18))
        row.tap()
        if let savedDay {
            riverLabel("Saved deadline · "+savedDay)
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'No calendar or deadline changed'")).firstMatch.exists)
        }
        riverLabel("Workspace Sprite")
        // Wait for the checked passage before scrolling to the task.
        // The compact form loads that section only as it comes into view.
        riverLabel("Suggested deadline · "+(deadline ?? expectedRiverDate))
    }
    func testPrepareRiverBriefOnTablet() {
        riverNote()
        navigationMenu("Work sessions")
        let new=app.buttons["New session"].firstMatch
        if !new.waitForExistence(timeout:3) {riverButton("Enable scheduling")}
        XCTAssertTrue(new.waitForExistence(timeout:15))
        riverButton("Close")
        openFilesAndSources()
        let note="Open file "+riverBrief+".txt"
        if !app.buttons[note].firstMatch.waitForExistence(timeout:2) {
            riverButton("Import file")
            let file=app.cells.matching(NSPredicate(format:"label BEGINSWITH %@ OR identifier BEGINSWITH %@",riverBrief,riverBrief)).firstMatch
            let folder=app.cells.matching(NSPredicate(format:"label == 'On My iPad' OR identifier == 'On My iPad'")).firstMatch
            if !file.waitForExistence(timeout:3) {
                let browse=app.buttons["Browse"].firstMatch
                if !folder.exists,browse.waitForExistence(timeout:3),browse.isHittable {browse.tap()}
                if folder.waitForExistence(timeout:3),folder.isHittable {folder.tap()}
            }
            app.revealRow(file)
            file.tap()
            let open=app.buttons["Open"].firstMatch
            if open.waitForExistence(timeout:2),open.isEnabled {open.tap()}
            let name=app.staticTexts[riverBrief+".txt"].firstMatch
            XCTAssertTrue(name.waitForExistence(timeout:12))
            riverButton("Confirm import")
            XCTAssertTrue(app.buttons[note].firstMatch.waitForExistence(timeout:20))
        }
        riverButton(note)
        riverButton("Prepare a session")
        let goal=app.descendants(matching:.any).matching(identifier:"Session goal").firstMatch
        app.revealRow(goal)
        goal.tap()
        goal.typeText(riverGoal)
        let done=app.buttons["Done"].firstMatch
        if done.exists && done.isHittable {done.tap()}
        riverToggle("Prepare later")
        riverButton("In one minute")
        riverButton("Schedule preparation")
        let waiting=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Waiting for the workspace Sprite'")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout:16))
        app.terminate()
    }
    func testReadAndKeepRiverPlanOnPhone() {
        riverNote()
        navigationMenu("Review & alerts")
        riverButton("Session "+riverGoal)
        riverLabel("Suggested deadline · "+expectedRiverDate)
        riverLabel("Submission due "+expectedRiverDate)
        riverButton("Open source passage")
        riverLabel("Submission due "+expectedRiverDate)
        let bars=app.navigationBars["Source passage"].firstMatch
        XCTAssertTrue(bars.waitForExistence(timeout:12))
        bars.buttons.firstMatch.tap()
        XCTAssertTrue(bars.waitForNonExistence(timeout:10))
        riverButton("Keep plan")
        let keep=app.buttons["Return to review"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["Schedule task"].exists)
        app.terminate()
    }
    func testLinkRiverTaskOnPhone() {
        savedRiverSession()
        if !app.buttons["Schedule task"].firstMatch.waitForExistence(timeout:2) {
            chooseTaskNote("Riverside notes")
            riverButton("Add project task")
        }
        app.revealRow(app.buttons["Schedule task"].firstMatch)
        XCTAssertTrue(app.buttons["Voice answers for this note"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Open in Focus"].exists)
        XCTAssertFalse(app.buttons["Add project task"].exists)
        app.terminate()
    }
    private func riverReminder() {
        riverLabel("Schedule saved to workspace")
        let saved=app.cells.containing(.any,identifier:"session.reminder").firstMatch
        app.revealRow(saved)
        let expected="15 minutes before deadline"
        XCTAssertTrue(saved.descendants(matching:.any).matching(NSPredicate(
            format:"value == %@ OR label CONTAINS %@",expected,expected)).firstMatch.exists)
    }
    private func calendarState()->String {
        let title=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
        let shown=["Schedule task","Reminder times","Work sessions","Review & alerts"].filter{app.navigationBars[$0].firstMatch.exists}
        let controls=["Starts all day","Pin this time","Set earliest start","Use suggested date","Set hard deadline"]
            .filter{app.switches[$0].firstMatch.exists}
        return "Calendar snapshot bars \(shown), switches \(controls), field \(title.exists), alert \(app.alerts.count)"
    }
    // Stay inside the iPad editor, away from the date picker.
    private func calendarControl(_ item:XCUIElement,in viewport:CGRect,file:StaticString=#filePath,line:UInt=#line) {
        XCTAssertFalse(viewport.isEmpty,file:file,line:line)
        for _ in 0..<8 {
            let visible=item.waitForExistence(timeout:1)
            if visible && viewport.insetBy(dx:0,dy:18).contains(CGPoint(x:item.frame.midX,y:item.frame.midY))
                && item.isHittable {return}
            let towardEnd = !visible || item.frame.midY>viewport.midY
            func point(_ fraction:CGFloat)->XCUICoordinate {
                app.coordinate(withNormalizedOffset:.zero).withOffset(
                    CGVector(dx:viewport.minX+viewport.width*0.14,dy:viewport.minY+viewport.height*fraction))
            }
            point(towardEnd ? 0.77:0.31).press(forDuration:0.08,thenDragTo:point(towardEnd ? 0.31:0.77),
                withVelocity:.slow,thenHoldForDuration:0.16)
        }
        XCTFail(calendarState(),file:file,line:line)
    }
    func testScheduleRiverTaskOnTablet() {
        savedRiverSession()
        confirmRiverSchedule(title:riverGoal,deadline:expectedRiverDate)
    }
    private func confirmRiverSchedule(title:String,deadline:String,checkPassage:Bool=false) {
        if !app.buttons["Open in Focus"].firstMatch.waitForExistence(timeout:2) {
            riverButton("Schedule task")
            let field=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
            let editor=app.navigationBars["Schedule task"].firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout:12),calendarState())
            let expected=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",title),object:field)
            XCTAssertEqual(XCTWaiter.wait(for:[expected],timeout:12),.completed,calendarState())
            XCTAssertEqual(field.value as? String,title)
            let calendar=app.collectionViews.containing(.any,identifier:"Calendar title").firstMatch
            XCTAssertTrue(calendar.waitForExistence(timeout:6),calendarState())
            let viewport=calendar.frame.intersection(app.frame)
            calendarControl(app.switches["Use suggested date"].firstMatch,in:viewport)
            XCTAssertTrue(app.staticTexts["Suggested in the brief · "+deadline].firstMatch.exists)
            if checkPassage {
                calendarControl(app.buttons["Check original passage"].firstMatch,in:viewport)
                riverButton("Check original passage")
                riverLabel("Submission due "+deadline)
                let passage=app.navigationBars["Source passage"].firstMatch
                XCTAssertTrue(passage.waitForExistence(timeout:12))
                passage.buttons.firstMatch.tap()
                XCTAssertTrue(passage.waitForNonExistence(timeout:10))
                calendarControl(app.switches["Use suggested date"].firstMatch,in:viewport)
            }
            riverToggle("Use suggested date")
            calendarControl(app.buttons["Reminders · 0"].firstMatch,in:viewport)
            riverButton("Reminders · 0")
            riverToggle("15 minutes before")
            let nav=app.navigationBars["Reminder times"].firstMatch
            XCTAssertTrue(nav.waitForExistence(timeout:10))
            nav.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["Reminders · 1"].firstMatch.waitForExistence(timeout:10))
            riverButton("Save",up:false)
            let confirm=app.buttons["Save changes"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout:10))
            let summary=app.alerts.staticTexts.matching(NSPredicate(format:"label CONTAINS '15 minutes before deadline'")).firstMatch
            XCTAssertTrue(summary.waitForExistence(timeout:6))
            confirm.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout:15))
        }
        riverReminder()
        app.revealRow(app.buttons["Open in Focus"].firstMatch)
        app.terminate()
    }
    private func offerRiverFocus() {
        savedRiverSession()
        riverButton("Open in Focus")
        let task=app.buttons["focus.task"].firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:12))
        XCTAssertTrue((task.value as? String)?.contains(riverGoal)==true)
        riverButton("Use scheduled time · 30 min")
        riverButton("Start focus")
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout:15))
        XCTAssertEqual(outcome.label,riverGoal)
        let offer=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Offer to iPhone'"))
        app.revealRow(offer.firstMatch)
        XCTAssertEqual(offer.count,1)
        XCTAssertTrue(offer.firstMatch.wait(for:\.isEnabled,toEqual:true,timeout:12))
        offer.firstMatch.tap()
        let cancel=app.buttons["Cancel transfer"].firstMatch
        // The new waiting notice can move Cancel below the fold.
        if !cancel.wait(for:\.isHittable,toEqual:true,timeout:4) {app.revealRow(cancel)}
        XCTAssertTrue(cancel.waitForExistence(timeout:15))
        XCTAssertTrue(cancel.wait(for:\.isEnabled,toEqual:true,timeout:15))
    }
    func testOfferRiverFocusFromTablet() {
        offerRiverFocus()
        app.terminate()
    }
    func testCancelRiverTransferOnTablet() {
        offerRiverFocus()
        riverButton("Cancel transfer")
        XCTAssertTrue(app.buttons["Cancel transfer"].firstMatch.waitForNonExistence(timeout:15))
        let offer=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Offer to iPhone'"))
        app.revealRow(offer.firstMatch,up:false)
        XCTAssertEqual(offer.count,1)
        XCTAssertTrue(offer.firstMatch.wait(for:\.isEnabled,toEqual:true,timeout:15))
        XCTAssertFalse(app.buttons["Accept transfer"].exists)
        riverButton("End session",up:false)
        riverButton("Finish session")
        XCTAssertTrue(app.buttons["Start focus"].firstMatch.waitForExistence(timeout:18))
        XCTAssertTrue(app.buttons["Sync now"].firstMatch.waitForNonExistence(timeout:18))
        XCTAssertFalse(app.staticTexts["Focus outcome"].exists)
        app.terminate()
    }
    func testAcceptRiverFocusOnPhone() {
        riverNote()
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey("t",modifierFlags:[.option,.command])
        let outcome=app.staticTexts["Focus outcome"].firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout:18))
        XCTAssertEqual(outcome.label,riverGoal)
        if !app.buttons["End session"].exists {
            riverButton("Accept transfer")
            riverButton("Take control")
            XCTAssertTrue(app.buttons["Accept transfer"].firstMatch.waitForNonExistence(timeout:15))
        }
        riverButton("Open task passage",up:false)
        riverLabel("Submission due "+expectedRiverDate)
        let bar=app.navigationBars["Source passage"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout:10))
        bar.buttons.firstMatch.tap()
        riverButton("End session")
        riverButton("Finish session")
        XCTAssertTrue(app.buttons["Start focus"].firstMatch.waitForExistence(timeout:18))
        XCTAssertFalse(outcome.exists)
        app.terminate()
    }

    private func riverSearch() {
        savedRiverSession()
        riverButton("Find project context")
        enterSiltQuery()
    }
    private func enterSiltQuery() {
        let question=app.descendants(matching:.any).matching(identifier:"Words to look up").firstMatch
        XCTAssertTrue(question.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["Also search other projects"].exists)
        let find=app.buttons["Find exact words"].firstMatch
        question.tap()
        question.typeText("suspended silt")
        let done=app.buttons["Done"].firstMatch
        if done.exists && done.isHittable {done.tap()}
        XCTAssertTrue(find.wait(for:\.isEnabled,toEqual:true,timeout:10))
        XCTAssertEqual(question.value as? String,"suspended silt")
        riverButton("Find exact words")
    }
    func testCheckRiverOriginalFromPlan() {
        riverSearch()
        openRiverOriginal()
    }
    private func openRiverOriginal(cite:Bool=false) {
        riverButton("Open original · version 1")
        riverLabel("suspended silt")
        let bar=app.navigationBars["Source passage"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout:12))
        if cite {
            riverButton("Cite in answer")
            XCTAssertTrue(bar.waitForNonExistence(timeout:12))
            XCTAssertTrue(app.navigationBars["Check sources"].firstMatch.waitForNonExistence(timeout:10))
        } else {
            bar.buttons.firstMatch.tap()
            XCTAssertTrue(bar.waitForNonExistence(timeout:8))
            app.terminate()
        }
    }
    private func findRiverResult() {
        let field=app.descendants(matching:.any).matching(identifier:"Words to look up").firstMatch
        let form=app.collectionViews.containing(.any,identifier:"Words to look up").firstMatch
        let viewport=(form.exists ? form.frame:app.frame).intersection(app.frame)
        let original=app.buttons["Open original · version 1"].firstMatch
        let title=app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS 'Carry River Assignment'")).firstMatch
        let save=app.buttons["Remember this passage"].firstMatch
        // The phone shows a keyboard under the search. Drag within the
        // form itself, retaining the title even if it scrolls out of view.
        var matched=false,located=false
        for _ in 0..<7 {
            if title.exists && title.label.contains(riverBrief) {matched=true}
            if original.waitForExistence(timeout:2) {located=true}
            if matched && located && save.exists && save.isHittable {
                XCTAssertEqual(app.buttons.matching(NSPredicate(format:"label == 'Remember this passage'")).count,1)
                return
            }
            let bottom=min(viewport.maxY,app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY:viewport.maxY)
            func point(_ fraction:CGFloat)->XCUICoordinate {
                app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:viewport.midX,dy:viewport.minY+(bottom-viewport.minY)*fraction))
            }
            point(0.77).press(forDuration:0.05,thenDragTo:point(0.32),withVelocity:.slow,thenHoldForDuration:0.2)
        }
        let states=["Check the current","The workspace changed","Unable to recheck","No current passage",
                    "Project context","suspended silt","Find exact words","Checking originals","Remember this passage",
                    "Choose an active","Saved passage","The sources changed","Originals","Keep for"]
        let shown=states.filter{word in app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@",word)).firstMatch.exists}
        let exact=field.exists && field.value as? String=="suspended silt"
        XCTFail("Search state \(shown), title \(matched), version \(located), exact \(exact), keyboard \(app.keyboards.count)")
    }
    func testRememberRiverBriefOnPhone() {
        riverSearch()
        findRiverResult()
        riverButton("Remember this passage")
        riverLabel("Exact lookup only")
        XCTAssertTrue(app.buttons["Inspect and compare"].firstMatch.exists)
        app.terminate()
    }
    func testInspectSavedRiverBriefOnTablet() {
        savedRiverSession()
        riverButton("Find project context")
        let saved=app.segmentedControls.buttons["Saved"].firstMatch
        XCTAssertTrue(saved.wait(for:\.isHittable,toEqual:true,timeout:12))
        saved.tap()
        riverLabel("Exact lookup only")
        riverButton("Inspect and compare")
        openRiverOriginal()
    }
    private func riverAnswer(_ state:String)->XCUIElementQuery {
        app.buttons.matching(NSPredicate(format:"label CONTAINS 'What does this passage mean?' AND label CONTAINS 'Riverside notes' AND label CONTAINS %@",state))
    }
    func testAttachRiverAnswerOnPhone() {
        savedRiverSession()
        riverReminder()
        riverButton("Voice answers for this note",up:false)
        let draft=riverAnswer("Draft")
        XCTAssertTrue(app.buttons["New voice answer"].firstMatch.waitForExistence(timeout:12))
        XCTAssertEqual(riverAnswer("Recorded").count,0)
        if draft.firstMatch.waitForExistence(timeout:3) {
            XCTAssertEqual(draft.count,1)
            draft.firstMatch.tap()
        } else {
            riverButton("New voice answer")
            let prepare=app.buttons["Prepare answer"].firstMatch
            XCTAssertTrue(prepare.waitForExistence(timeout:12))
            XCTAssertTrue(prepare.wait(for:\.isEnabled,toEqual:true,timeout:8))
            prepare.tap()
        }
        riverButton("Choose a voice memo")
        let file=app.cells.matching(NSPredicate(format:"label BEGINSWITH 'Carry River Explanation' OR identifier BEGINSWITH 'Carry River Explanation'")).firstMatch
        let folder=app.cells.matching(NSPredicate(format:"label == 'On My iPhone' OR identifier == 'On My iPhone'")).firstMatch
        if !file.waitForExistence(timeout:2) {
            let browse=app.buttons["Browse"].firstMatch
            if !folder.exists,browse.waitForExistence(timeout:3),browse.isHittable {browse.tap()}
            if folder.waitForExistence(timeout:3),folder.isHittable {folder.tap()}
        }
        app.revealRow(file);file.tap()
        let open=app.buttons["Open"].firstMatch
        if open.waitForExistence(timeout:2),open.isEnabled {open.tap()}
        let add=app.buttons["Add recording here"].firstMatch
        if !add.waitForExistence(timeout:12) {
            let invalid=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Choose a playable M4A'")).firstMatch.exists
            XCTAssertFalse(invalid,"Voice import rejected the selected audio")
            app.revealRow(add)
        }
        riverLabel("Carry River Explanation.m4a")
        XCTAssertFalse(app.buttons["Send recording to Carry"].exists)
        riverButton("Add recording here")
        riverLabel("Recording saved here")
        XCTAssertFalse(app.buttons["Transcribe with Deepgram"].exists)
        app.terminate()
        app.launchResumingNote()
        savedRiverSession()
        riverButton("Voice answers for this note")
        let answer=riverAnswer("Recorded")
        XCTAssertTrue(answer.firstMatch.waitForExistence(timeout:12))
        XCTAssertEqual(answer.count,1)
        XCTAssertEqual(riverAnswer("Draft").count,0)
        answer.firstMatch.tap()
        riverLabel("Recording saved here")
        XCTAssertTrue(app.buttons["Play selected recording"].firstMatch.exists)
        app.terminate()
    }

    // Connect only the isolated test account selected by the operator. The
    // provider version comes from the checked source, never from a sample.
    private var boxRiverGoal:String {"Compare the river readings after rain"}
    private var boxRiverFile:String {"Carry River Brief.txt"}
    private func riverRevision(_ key:String) throws ->String {
        let number=try XCTUnwrap(ProcessInfo.processInfo.environment["CARRY_HANDOFF_"+key])
        XCTAssertNotNil(number.range(of:"^[0-9]{1,30}$",options:.regularExpression))
        return number
    }
    private func riverFiles(expected:String?=nil) {
        riverNote(expected:expected)
        openFilesAndSources()
    }
    func testConnectRiverAssignmentOnTablet() throws {
        let initial=try riverRevision("SOURCE_REVISION")
        riverFiles()
        let box=app.buttons["Box sources"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout:22))
        riverButton("Box sources")
        if !app.buttons["Inspect source"].firstMatch.waitForExistence(timeout:2) {
            riverButton("Box account")
            let accounts=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Box account ending '"))
            XCTAssertTrue(accounts.firstMatch.wait(for:\.isHittable,toEqual:true,timeout:8))
            XCTAssertEqual(accounts.count,1)
            accounts.firstMatch.tap()
            let preview=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",boxRiverFile)).firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout:25))
            riverLabel("Revision "+initial)
            XCTAssertFalse(app.buttons["Import sample file"].exists)
            let link=app.buttons["Connect selected file"].firstMatch
            XCTAssertTrue(link.exists)
            XCTAssertFalse(link.isEnabled)
            let field=app.textFields["Box purpose"].firstMatch
            app.revealRow(field)
            field.tap()
            field.typeText("Check the river assignment before class")
            let done=app.buttons["Done"].firstMatch
            if done.exists && done.isHittable {done.tap()}
            let copies=app.switches.matching(NSPredicate(format:"label BEGINSWITH 'Allow separate copies in folder '")).firstMatch
            app.revealRow(copies)
            XCTAssertTrue(copies.label.hasSuffix("Each copy needs approval."))
            riverToggle(copies.label)
            riverButton("Connect selected file")
        }
        XCTAssertTrue(app.buttons["Inspect source"].firstMatch.waitForExistence(timeout:35))
        riverLabel("Imported revision "+initial)
        riverLabel("Approved copies to folder")
        XCTAssertFalse(app.buttons["Simulate a provider change"].exists)
        XCTAssertTrue(app.buttons["Export a copy"].firstMatch.exists)
        app.terminate()
    }
    func testScheduleBoxRiverOnTablet() throws {
        let initial=try riverRevision("SOURCE_REVISION")
        riverFiles()
        riverButton("Open file "+boxRiverFile)
        riverButton("Prepare a session")
        let picked=app.descendants(matching:.any).matching(NSPredicate(
            format:"value CONTAINS %@ OR label CONTAINS %@",boxRiverFile+" · v"+initial,boxRiverFile+" · v"+initial)).firstMatch
        XCTAssertTrue(picked.waitForExistence(timeout:10))
        let consent=app.switches["Use the latest Box revision"].firstMatch
        XCTAssertTrue(consent.waitForExistence(timeout:10))
        XCTAssertNotEqual(consent.value as? String,"1")
        riverToggle("Use the latest Box revision")
        scheduleRiverGoal(boxRiverGoal)
    }
    private func scheduleRiverGoal(_ outcome:String,nearWake:Date?=nil) {
        let goal=app.descendants(matching:.any).matching(identifier:"Session goal").firstMatch
        app.revealRow(goal)
        goal.tap()
        goal.typeText(outcome)
        let done=app.buttons["Done"].firstMatch
        if done.exists && done.isHittable {done.tap()}
        riverToggle("Prepare later")
        if let nearWake {
            // Exercise the regular preset just before the owner-configured
            // wake. Do not create a late request or change a device clock.
            let preset=app.buttons["In one minute"].firstMatch
            app.revealRow(preset)
            let wait=nearWake.timeIntervalSinceNow-70
            guard wait>=0,wait<480 else {
                XCTFail("The verified wake window is no longer reachable.")
                return
            }
            if wait>0 {
                let ready=expectation(description:"Use the preset for the confirmed provider wake")
                DispatchQueue.main.asyncAfter(deadline:.now()+wait){ready.fulfill()}
                guard XCTWaiter.wait(for:[ready],timeout:wait+4) == .completed else {
                    XCTFail("The preparation window was missed.")
                    return
                }
            }
            guard nearWake.timeIntervalSinceNow>61,preset.isHittable else {
                XCTFail("Keep the source unchanged after a missed window.")
                return
            }
        }
        riverButton("In one minute")
        riverButton("Schedule preparation")
        let waiting=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Waiting for the workspace Sprite'")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout:16))
        app.terminate()
    }
    func testReviewRevisedRiverPlanOnPhone() throws {
        let initial=try riverRevision("SOURCE_REVISION")
        let current=try riverRevision("UPDATED_REVISION")
        XCTAssertNotEqual(initial,current)
        riverInbox()
        riverButton("Session "+boxRiverGoal)
        riverLabel("Box changed · v"+initial+" → v"+current)
        let affected=app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS %@",
            diagramTask,"Check this task against the new brief · v"+initial)).firstMatch
        app.revealRow(affected)
        XCTAssertTrue(affected.isEnabled)
        riverLabel("Suggested deadline · 2027-01-08")
        riverLabel("Submission due 2027-01-08")
        XCTAssertFalse(app.buttons["Schedule task"].exists)
        riverButton("Open source passage")
        riverLabel("Submission due 2027-01-08")
        let bars=app.navigationBars["Source passage"].firstMatch
        XCTAssertTrue(bars.waitForExistence(timeout:12))
        bars.buttons.firstMatch.tap()
        XCTAssertTrue(bars.waitForNonExistence(timeout:10))
        riverButton("Compare revisions",up:false)
        riverLabel("Submission due 2027-01-06")
        riverLabel("Submission due 2027-01-08")
        riverLabel("Include a second reading after rain")
        app.terminate()
    }

    private func riverCopyPreview() {
        riverLabel("folder ")
        riverLabel("Study notes · ")
        riverLabel("Riverside notes")
        riverLabel(first+second)
        XCTAssertFalse(app.buttons["Create sample copy"].exists)
    }
    func testPreviewRiverCopyOnTablet() throws {
        let current=try riverRevision("UPDATED_REVISION")
        riverFiles()
        riverButton("Box sources")
        riverLabel(boxRiverFile+" · Revision "+current)
        riverButton("Export a copy")
        riverButton("Preview copy")
        riverCopyPreview()
        app.revealRow(app.buttons["Approve this version"].firstMatch)
        XCTAssertFalse(app.buttons["Create Box copy"].exists)
        app.terminate()
    }
    func testApproveRiverCopyOnPhone() throws {
        _=try riverRevision("UPDATED_REVISION")
        XCTAssertEqual(ProcessInfo.processInfo.environment["CARRY_HANDOFF_SAVE_COPY"],"one")
        riverInbox()
        riverButton("Decision Preview Box copy")
        riverCopyPreview()
        XCTAssertFalse(app.buttons["Create Box copy"].exists)
        riverButton("Approve this version")
        riverButton("Create Box copy")
        let checked=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Read back the separate copy'")).firstMatch
        XCTAssertTrue(checked.waitForExistence(timeout:40))
        XCTAssertFalse(app.buttons["Create Box copy"].exists)
        app.terminate()
    }
    func testVerifyRiverCopyOnTablet() throws {
        _=try riverRevision("UPDATED_REVISION")
        riverNote()
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey("r",modifierFlags:[.option,.command])
        riverButton("Results")
        riverButton("Decision Preview Box copy")
        riverLabel("Read back the separate copy")
        riverButton("Check both files")
        let match=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Copy matches the approved contents'")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout:30))
        riverLabel("Original matches the imported revision")
        XCTAssertFalse(app.buttons["Create Box copy"].exists)
        app.terminate()
    }

    private var diagramTask:String {"Draw the reed beds for the seminar"}
    func testLinkTaskToOriginalRiverBriefOnTablet() throws {
        let initial=try riverRevision("SOURCE_REVISION")
        riverNote()
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey("f",modifierFlags:[.shift,.command])
        let query=app.textFields["Find in workspace"].firstMatch
        XCTAssertTrue(query.wait(for:\.isHittable,toEqual:true,timeout:12))
        query.tap()
        query.typeText("seminar")
        let found=app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS[c] 'seminar'",boxRiverFile))
        XCTAssertTrue(found.firstMatch.waitForExistence(timeout:18))
        XCTAssertEqual(found.count,1)
        app.revealRow(found.firstMatch)
        found.firstMatch.tap()
        riverLabel(" · v"+initial)
        riverLabel("Bring a diagram of the reed beds to the seminar")
        let task=app.textFields["New task"].firstMatch
        app.revealRow(task)
        task.tap()
        task.typeText(diagramTask)
        let done=app.buttons["Done"].firstMatch
        if done.exists && done.isHittable {done.tap()}
        riverButton("Link task to passage")
        let saved=app.staticTexts["Task linked to passage."].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout:15))
        app.terminate()
    }
    private func recordedRiverAnswer() {
        riverNote()
        navigationMenu("Voice answers for this note")
        let answer=riverAnswer("Recorded")
        XCTAssertTrue(answer.firstMatch.waitForExistence(timeout:15))
        XCTAssertEqual(answer.count,1)
        answer.firstMatch.tap()
        riverLabel("Recording saved here")
    }

    func testSendRiverRecordingToWorkspaceOnPhone() {
        XCTAssertEqual(ProcessInfo.processInfo.environment["CARRY_HANDOFF_VOICE"],"one-recording")
        recordedRiverAnswer()
        XCTAssertFalse(app.buttons["Transcribe with Deepgram"].exists)
        riverButton("Send a copy to Carry")
        riverButton("Send recording to Carry")
        riverLabel("Allow this recording to leave your device?")
        riverButton("Confirm")
        let receipt=app.buttons["Check receipt"].firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout:30))
        riverLabel("Stored · waiting for permission")
        app.revealRow(app.buttons["Transcribe with Deepgram"].firstMatch)
        XCTAssertFalse(app.buttons["Version 1 · Deepgram"].exists)
        app.terminate()
    }

    func testTranscribeRiverAnswerOnPhone() {
        XCTAssertEqual(ProcessInfo.processInfo.environment["CARRY_HANDOFF_VOICE"],"one-transcription")
        recordedRiverAnswer()
        riverButton("Check receipt")
        riverLabel("Stored · waiting for permission")
        riverButton("Transcribe with Deepgram")
        riverLabel("Send this recording to Deepgram?")
        riverButton("Confirm")
        let version=app.buttons["Version 1 · Deepgram"].firstMatch
        XCTAssertTrue(version.waitForExistence(timeout:45))
        XCTAssertFalse(app.buttons["Transcribe with Deepgram"].exists)
        useRiverTranscript()
    }

    private func useRiverTranscript() {
        riverButton("Version 1 · Deepgram")
        let words=app.staticTexts.matching(NSPredicate(format:"label CONTAINS[c] 'silt' OR label CONTAINS[c] 'river'")).firstMatch
        app.revealRow(words)
        XCTAssertFalse(words.label.isEmpty)
        riverButton("Use these words")
        riverLabel("Linked to connected transcript 1")
        XCTAssertFalse(app.buttons["Open review"].exists)
        app.terminate()
    }

    func testReadRiverTranscriptReceiptOnPhone() {
        recordedRiverAnswer()
        riverButton("Check receipt")
        riverLabel("Transcript ready")
        XCTAssertFalse(app.buttons["Transcribe with Deepgram"].exists)
        useRiverTranscript()
    }

    private func relatedAccess() {
        XCTAssertEqual(ProcessInfo.processInfo.environment["CARRY_HANDOFF_MEMORY"],"carry-memory")
    }
    func testIndexSavedRiverSourceOnTablet() {
        indexRiverSource(storesText:false)
    }
    func testApproveRiverTextStorageOnTablet() {
        XCTAssertEqual(ProcessInfo.processInfo.environment["CARRY_HANDOFF_DOCUMENT"],"approved-excerpt")
        indexRiverSource(storesText:true)
    }
    private func indexRiverSource(storesText:Bool) {
        relatedAccess()
        savedRiverSession()
        riverButton("Find project context")
        let saved=app.segmentedControls.buttons["Saved"].firstMatch
        XCTAssertTrue(saved.wait(for:\.isHittable,toEqual:true,timeout:15))
        saved.tap()
        riverButton("Preview for related search")
        riverLabel("suspended silt")
        if storesText {
            riverLabel("Related search saves a copy of these words in Pinecone.")
            XCTAssertFalse(app.buttons["Index these words"].exists)
            riverButton("Review text storage")
            riverLabel("Save this text in Pinecone?")
            riverLabel("Pinecone will save the words shown")
            XCTAssertFalse(app.buttons["Confirm"].exists)
            riverButton("Save passage in Pinecone")
        } else {
            riverButton("Index these words")
            riverLabel("Index this saved passage?")
            riverButton("Confirm")
        }
        let ack=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Pinecone acknowledged the write'")).firstMatch
        if !ack.waitForExistence(timeout:12) {app.revealRow(ack,up:false)}
        XCTAssertTrue(ack.waitForExistence(timeout:32))
        riverLabel("Sent · visibility unconfirmed")
        XCTAssertFalse(app.buttons["Index these words"].exists)
        XCTAssertFalse(app.buttons["Review text storage"].exists)
        app.terminate()
    }
    private func checkRiverIndex(removalPending:Bool) {
        relatedAccess()
        riverNote()
        if !app.buttons["Project memory"].firstMatch.isHittable {riverButton("Study tools")}
        riverButton("Project memory")
        let controls=app.segmentedControls.buttons["Controls"].firstMatch
        XCTAssertTrue(controls.wait(for:\.isHittable,toEqual:true,timeout:12))
        controls.tap()
        if removalPending {
            riverLabel("1 excluded from search, awaiting confirmed removal.")
        }
        riverButton("Check index")
        riverLabel("Check the connected index?")
        riverButton("Confirm")
        let done=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Index receipts'")).firstMatch
        if !done.waitForExistence(timeout:3) {app.revealRow(done,up:false)}
        XCTAssertTrue(done.waitForExistence(timeout:18))
        let saved=app.segmentedControls.buttons["Saved"].firstMatch
        if !saved.wait(for:\.isHittable,toEqual:true,timeout:3) {app.revealRow(saved,up:false)}
        XCTAssertTrue(saved.wait(for:\.isHittable,toEqual:true,timeout:15))
        saved.tap()
        riverLabel(riverBrief+".txt")
        XCTAssertFalse(app.staticTexts["Excluded · removal pending"].exists)
    }
    func testClearUnconfirmedRiverIndexOnTablet() {
        checkRiverIndex(removalPending:true)
        riverLabel("Exact lookup only")
        app.revealRow(app.buttons["Preview for related search"].firstMatch)
        XCTAssertFalse(app.staticTexts["Visible in related search"].exists)
        app.terminate()
    }
    func testVerifyRiverIndexReadbackOnTablet() {
        checkRiverIndex(removalPending:false)
        riverLabel("Visible in related search")
        XCTAssertFalse(app.buttons["Index these words"].exists)
        app.terminate()
    }
    func testRecallRiverSourceFromAnswerOnPhone() {
        relatedAccess()
        recordedRiverAnswer()
        riverButton("Check project sources")
        riverButton("Use answer words")
        let field=app.descendants(matching:.any).matching(identifier:"Words to look up").firstMatch
        let query=field.value as? String ?? ""
        XCTAssertTrue(!query.isEmpty && query.utf16.count<=240)
        XCTAssertTrue(query.localizedCaseInsensitiveContains("silt"))
        XCTAssertFalse(app.buttons["Also search other projects"].exists)
        // Phrase the question differently from both the transcript and
        // the assignment. Check exact lookup before using the allowance.
        let paraphrase="How do fine sediment particles affect river water clarity downstream?"
        XCTAssertNotEqual(query,paraphrase)
        let clear=app.buttons["memory.clear"].firstMatch
        XCTAssertTrue(clear.wait(for:\.isHittable,toEqual:true,timeout:6))
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout:5))
        XCTAssertFalse((field.value as? String ?? "").contains(query))
        field.tap()
        field.typeText(paraphrase)
        XCTAssertEqual(field.value as? String,paraphrase)
        if app.keyboards.firstMatch.exists {
            let done=app.buttons["memory.done"].firstMatch
            XCTAssertTrue(done.wait(for:\.isHittable,toEqual:true,timeout:5))
            done.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:5))
            XCTAssertEqual(field.value as? String,paraphrase)
        }
        riverButton("Find exact words")
        let empty=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'No current passage matched'")).firstMatch
        if !empty.waitForExistence(timeout:6) {app.revealRow(empty,up:false)}
        XCTAssertTrue(empty.exists)
        XCTAssertFalse(app.buttons["Open original · version 1"].exists)
        riverButton("Include related passages")
        riverLabel("Look for related passages?")
        riverLabel("Send “"+paraphrase+"” to Pinecone for this search?")
        riverButton("Confirm")
        let checked=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Related saved passage · checked against original'")).firstMatch
        if !checked.waitForExistence(timeout:6) {app.revealRow(checked)}
        XCTAssertTrue(checked.waitForExistence(timeout:30))
        XCTAssertFalse(empty.exists)
        riverLabel(riverBrief+".txt")
        riverLabel("suspended silt")
        openRiverOriginal(cite:true)
        app.revealRow(app.buttons["Check proposed citation"].firstMatch)
        app.terminate()
    }
    private func riverTranscript() throws ->String {
        let words=try XCTUnwrap(ProcessInfo.processInfo.environment["CARRY_HANDOFF_RIVER_WORDS"])
        XCTAssertTrue(words.localizedCaseInsensitiveContains("silt"))
        XCTAssertTrue(words.utf16.count<=240)
        return words
    }
    func testProposeRiverTranscriptOnPhone() throws {
        let words=try riverTranscript()
        recordedRiverAnswer()
        if ProcessInfo.processInfo.environment["CARRY_HANDOFF_CITED"]=="yes" {
            app.revealRow(app.buttons["Check proposed citation"].firstMatch)
        } else {
            riverButton("Propose adding after the passage")
        }
        riverButton("Check receipt")
        riverLabel("Transcript ready")
        riverButton("Send to Review")
        verifyPendingRiverAnswer(words)
        app.terminate()
    }
    func testResumePendingRiverTranscriptOnPhone() throws {
        let words=try riverTranscript()
        riverInbox()
        let row="Decision Explanation · Riverside notes"
        XCTAssertEqual(app.buttons.matching(identifier:row).count,1)
        riverButton(row)
        verifyPendingRiverAnswer(words)
        app.terminate()
    }
    private func verifyPendingRiverAnswer(_ words:String) {
        // A full proposed paragraph can exceed XCTest's identifier limit.
        // Compare the complete visible text in each of the two sections.
        for text in [first+second,first+second+" "+words] {
            let row=app.staticTexts.matching(NSPredicate(format:"label == %@",text)).firstMatch
            if !row.waitForExistence(timeout:4) {app.revealRow(row)}
            XCTAssertTrue(row.waitForExistence(timeout:20))
            XCTAssertEqual(row.label,text)
        }
        XCTAssertFalse(app.buttons["Apply approved edit"].exists)
        app.revealRow(app.buttons["Approve this version"].firstMatch)
        XCTAssertFalse(app.buttons["Apply approved edit"].exists)
    }
    func testAcceptRiverTranscriptOnTablet() throws {
        let words=try riverTranscript()
        riverNote()
        app.typeKey(.leftArrow,modifierFlags:[])
        app.typeKey("r",modifierFlags:[.option,.command])
        riverButton("Decision Explanation · Riverside notes")
        let proposed=first+second+" "+words
        if ProcessInfo.processInfo.environment["CARRY_HANDOFF_CITED"]=="yes" {openSelectedCitation()}
        verifyPendingRiverAnswer(words)
        riverButton("Approve this version")
        riverButton("Apply approved edit")
        verifySavedAnswer(afterApply:true)
        app.terminate()
        app.launchResumingNote()
        waitForText(proposed)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        app.terminate()
    }
    func testReceiveApprovedRiverRevisionOnPhone() throws {
        let words=try riverTranscript()
        let proposed=first+second+" "+words
        waitForText(proposed)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        XCTAssertFalse(app.buttons["Sign in"].exists)
        if ProcessInfo.processInfo.environment["CARRY_HANDOFF_CITED"]=="yes" {
            verifyCitedParagraph(proposed)
        }
        app.terminate()
    }

    private var secondReading:String {"Include a second reading after rain and label both samples."}
    func testReviewAndUpdateRiverTaskOnPhone() throws {
        _=try riverRevision("UPDATED_REVISION")
        riverInbox()
        riverButton("Session "+boxRiverGoal)
        updateRequirement(task:diagramTask,old:"Bring a diagram of the reed beds to the seminar.",new:secondReading)
    }
    private func updateRequirement(task:String,old:String,new:String) {
        riverButton("Compare revisions")
        let affected="Review affected task "+task
        riverButton(affected)
        let review=app.navigationBars["Review task"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout:10))
        // Both the sheet and the comparison beneath it contain the same
        // two quotations. Check only the editable task's visible form.
        let sheet=app.collectionViews.containing(.any,identifier:"Revised task title").firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout:10))
        for phrase in [task,old,new] {
            let visible=sheet.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",phrase)).firstMatch
            XCTAssertTrue(visible.wait(for:\.isHittable,toEqual:true,timeout:10))
            XCTAssertTrue(visible.label.contains(phrase))
        }
        let field=sheet.descendants(matching:.any).matching(identifier:"Revised task title").firstMatch
        app.revealRow(field)
        XCTAssertEqual(field.value as? String,task)
        riverButton("Use revised wording")
        XCTAssertEqual(field.value as? String,new)
        riverButton("Update task")
        let approval=app.buttons["Save task changes"].firstMatch
        XCTAssertTrue(approval.waitForExistence(timeout:10))
        approval.tap()
        XCTAssertTrue(approval.waitForNonExistence(timeout:12))
        XCTAssertTrue(review.waitForNonExistence(timeout:24))
        XCTAssertTrue(field.waitForNonExistence(timeout:8))
        let receipt=app.staticTexts["Task updated. Dates and reminders stayed the same."].firstMatch
        if !receipt.waitForExistence(timeout:6) {app.revealRow(receipt,up:false)}
        XCTAssertTrue(receipt.exists)
        XCTAssertFalse(app.buttons[affected].exists)
        app.terminate()
    }
    func testReadRevisedRiverTaskOnTablet() throws {
        let current=try riverRevision("UPDATED_REVISION")
        riverInbox()
        riverButton("Session "+boxRiverGoal)
        // Session details live in a lazy form. Scroll the changed-task
        // section into view before reading or activating its link.
        let row=app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS %@",
            secondReading,"Cites the revised brief")).firstMatch
        app.revealRow(row)
        XCTAssertTrue(row.isHittable)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"label CONTAINS %@",diagramTask)).firstMatch.exists)
        XCTAssertTrue(row.wait(for:\.isEnabled,toEqual:true,timeout:12))
        row.tap()
        riverLabel(" · v"+current)
        riverLabel(secondReading)
        app.terminate()
    }

    private var checkedBoxGoal:String {"Review the two labelled readings"}
    func testScheduleCurrentBoxBriefOnTablet() throws {
        let current=try riverRevision("UPDATED_REVISION")
        try scheduleCurrentBrief(current,goal:checkedBoxGoal)
    }
    private func scheduleCurrentBrief(_ current:String,goal:String,expected:String?=nil,nearWake:Date?=nil) throws {
        riverFiles(expected:expected)
        riverButton("Box sources")
        riverLabel(boxRiverFile+" · Revision "+current)
        riverButton("Prepare a session")
        let shown=app.descendants(matching:.any).matching(NSPredicate(
            format:"value CONTAINS %@ OR label CONTAINS %@",boxRiverFile+" · v"+current,boxRiverFile+" · v"+current)).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout:10))
        let consent=app.switches["Use the latest Box revision"].firstMatch
        XCTAssertTrue(consent.waitForExistence(timeout:10))
        XCTAssertNotEqual(try XCTUnwrap(consent.value as? String),"1")
        scheduleRiverGoal(goal,nearWake:nearWake)
    }
    func testReceiveRestartedBoxPlanOnPhone() throws {
        let current=try riverRevision("UPDATED_REVISION")
        riverInbox()
        checkCurrentBrief(current,goal:checkedBoxGoal,due:"2027-01-08")
    }
    private func checkCurrentBrief(_ current:String,goal:String,due:String) {
        let requests=app.buttons.matching(identifier:"Session "+goal)
        if !requests.firstMatch.waitForExistence(timeout:10) {riverButton("Refresh decisions")}
        XCTAssertTrue(requests.firstMatch.waitForExistence(timeout:15))
        XCTAssertEqual(requests.count,1)
        riverButton("Session "+goal)
        riverLabel(boxRiverFile+" · v"+current)
        riverLabel("Workspace Sprite")
        // SwiftUI exposes the icon and the receipt text with the same ID.
        // Scroll to the timestamp itself, not the decorative checkmark.
        let proof=app.staticTexts.matching(identifier:"session.checkedBox").firstMatch
        app.revealRow(proof)
        XCTAssertTrue(proof.label.hasPrefix("Box checked · Prepared "))
        riverLabel("Suggested deadline · "+due)
        riverLabel("Submission due "+due)
        app.revealRow(app.buttons["Open source passage"].firstMatch)
        app.revealRow(app.buttons["Keep plan"].firstMatch)
        XCTAssertTrue(app.buttons["Dismiss plan"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Compare revisions"].exists)
        XCTAssertFalse(app.buttons["Schedule task"].exists)
        app.terminate()
    }

    // The phone verifies the review, source and date. Only provider timing
    // and the server receipt can show whether the Sprite woke autonomously.
    private var wakeGoal:String {"Check the revised fieldwork submission date"}
    private func wakeNote()throws->String {
        let flag=try XCTUnwrap(ProcessInfo.processInfo.environment["CARRY_HANDOFF_WAKE"])
        XCTAssertEqual(flag,"verified-window")
        if ProcessInfo.processInfo.environment["CARRY_HANDOFF_RIVER_WORDS"] != nil {
            return first+second+" "+(try riverTranscript())
        }
        return first+second
    }
    func testRequestScheduledFieldworkOnTablet() throws {
        let current=try riverRevision("CURRENT_REVISION")
        let seconds=try XCTUnwrap(ProcessInfo.processInfo.environment["CARRY_HANDOFF_WAKE_AT"].flatMap(TimeInterval.init))
        try scheduleCurrentBrief(current,goal:wakeGoal,expected:wakeNote(),nearWake:Date(timeIntervalSince1970:seconds))
    }
    func testReceiveScheduledFieldworkOnPhone() throws {
        let current=try riverRevision("CURRENT_REVISION")
        riverInbox(expected:try wakeNote())
        checkCurrentBrief(current,goal:wakeGoal,due:"2027-01-14")
    }
    func testVerifyScheduledSourceOnOriginalTablet() throws {
        let current=try riverRevision("CURRENT_REVISION")
        riverInbox(expected:try wakeNote())
        let result=app.buttons.matching(identifier:"Session "+wakeGoal)
        if !result.firstMatch.waitForExistence(timeout:10) {riverButton("Refresh decisions")}
        XCTAssertTrue(result.firstMatch.waitForExistence(timeout:15))
        XCTAssertEqual(result.count,1)
        riverButton("Session "+wakeGoal)
        riverLabel("Suggested deadline · 2027-01-14")
        riverButton("Open source passage")
        XCTAssertTrue(app.navigationBars["Source passage"].firstMatch.waitForExistence(timeout:12))
        riverLabel(boxRiverFile)
        riverLabel(" · v"+current)
        riverLabel("Submission due 2027-01-14")
        riverLabel("This is the current version.")
        riverButton("Open saved version")
        riverLabel("Revision "+current)
        riverButton("Verify original")
        riverLabel("Verified original · Revision "+current)
        riverLabel("Submission due 2027-01-14")
        app.terminate()
    }

    private var revisedDate:String {"2027-01-08"}
    func testKeepRevisedBoxPlanOnPhone() throws {
        _=try riverRevision("UPDATED_REVISION")
        riverInbox()
        riverButton("Session "+boxRiverGoal)
        riverLabel("Suggested deadline · "+revisedDate)
        riverLabel("Submission due "+revisedDate)
        riverButton("Keep plan")
        let kept=app.buttons["Return to review"].firstMatch
        XCTAssertTrue(kept.waitForExistence(timeout:18))
        XCTAssertFalse(app.buttons["Schedule task"].exists)
        app.terminate()
    }
    func testLinkExistingRevisedTaskOnPhone() throws {
        let revision=try riverRevision("UPDATED_REVISION")
        savedRiverSession(goal:boxRiverGoal,deadline:revisedDate)
        let link="Link existing task "+secondReading
        riverButton(link)
        let approval=app.buttons["Link this task"].firstMatch
        XCTAssertTrue(approval.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["Schedule task"].exists)
        approval.tap()
        XCTAssertTrue(approval.waitForNonExistence(timeout:10))
        let open=app.buttons["Open linked task passage"].firstMatch
        app.revealRow(open)
        XCTAssertFalse(app.buttons["Add project task"].exists)
        XCTAssertFalse(app.buttons[link].exists)
        riverButton("Open linked task passage")
        riverLabel(" · v"+revision)
        riverLabel(secondReading)
        app.terminate()
    }
    func testScheduleLinkedBoxTaskOnTablet() throws {
        _=try riverRevision("UPDATED_REVISION")
        savedRiverSession(goal:boxRiverGoal,deadline:revisedDate)
        XCTAssertFalse(app.buttons["Add project task"].exists)
        confirmRiverSchedule(title:secondReading,deadline:revisedDate,checkPassage:true)
    }
    func testReadLinkedBoxScheduleOnPhone() throws {
        let revision=try riverRevision("UPDATED_REVISION")
        savedRiverSession(goal:boxRiverGoal,deadline:revisedDate)
        riverReminder()
        riverButton("Open in Focus")
        let task=app.buttons["focus.task"].firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:15))
        XCTAssertTrue((task.value as? String)?.contains(secondReading)==true)
        riverButton("Open task passage")
        riverLabel(" · v"+revision)
        riverLabel(secondReading)
        app.terminate()
    }

    private func openScheduledDeadline() {
        savedRiverSession(goal:boxRiverGoal,deadline:revisedDate)
        riverReminder()
    }
    private func reminderReport(_ scheduled:Bool) {
        let status=app.staticTexts["session.delivery.15"].firstMatch
        app.revealRow(status)
        let expected=scheduled ? "Scheduled here · ":"Notifications off · in Carry only"
        let predicate=NSPredicate(format:"label BEGINSWITH %@",expected)
        let checked=XCTNSPredicateExpectation(predicate:predicate,object:status)
        XCTAssertEqual(XCTWaiter.wait(for:[checked],timeout:14),.completed)
        XCTAssertFalse(status.label.contains("Delivered"))
    }
    private func reminderDevice(_ device:String)->XCUIElement {
        riverButton("session.reminder.settings")
        let bar=app.navigationBars["This "+device].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout:10))
        return bar
    }
    func testScheduleSavedBoxRemindersHereOnPhone() {
        // Only on the dedicated simulator with the two invented deadlines.
        XCTAssertEqual(ProcessInfo.processInfo.environment["CARRY_HANDOFF_ALERTS"],"enable-here")
        openScheduledDeadline()
        reminderReport(false)
        let bar=reminderDevice("iPhone")
        riverButton("Allow reminders")
        riverButton("Continue")
        app.revealRow(app.buttons["Turn off reminders here"].firstMatch)
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout:8))
        reminderReport(true)
        app.terminate()
    }
    func testCheckSavedBoxReminderOnTablet() {
        openScheduledDeadline()
        reminderReport(false)
        _=reminderDevice("iPad")
        app.revealRow(app.buttons["Allow reminders"].firstMatch)
        XCTAssertFalse(app.buttons["Turn off reminders here"].exists)
        app.terminate()
    }
    func testRestoreSavedBoxReminderPreferenceOnPhone() {
        XCTAssertEqual(ProcessInfo.processInfo.environment["CARRY_HANDOFF_ALERTS"],"restore-here")
        openScheduledDeadline()
        reminderReport(true)
        let bar=reminderDevice("iPhone")
        riverButton("Turn off reminders here")
        app.revealRow(app.buttons["Allow reminders"].firstMatch)
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout:8))
        reminderReport(false)
        app.terminate()
    }

    // The second change affects a task that already has a calendar entry.
    // Wording, keeping the plan, linking the task and changing the date are
    // separate actions. Each stage can be resumed without repeating a write.
    private var finalRiverGoal:String {"Compare the sample collection times"}
    private var sampleTimes:String {"Label both samples with the time of each reading."}
    private var finalRiverDate:String {"2027-01-11"}
    func testPrepareTimedReadingsOnTablet() throws {
        try scheduleUpdatedReadings(current:riverRevision("UPDATED_REVISION"),outcome:finalRiverGoal)
    }
    private func scheduleUpdatedReadings(current:String,outcome:String) {
        riverFiles()
        riverButton("Box sources")
        riverLabel(boxRiverFile+" · Revision "+current)
        riverButton("Prepare a session")
        let consent=app.switches["Use the latest Box revision"].firstMatch
        XCTAssertTrue(consent.waitForExistence(timeout:10))
        XCTAssertNotEqual(consent.value as? String,"1")
        riverToggle("Use the latest Box revision")
        riverToggle("Prepare later")
        riverButton("In one minute")
        let selected=Date()
        let goal=app.descendants(matching:.any).matching(identifier:"Session goal").firstMatch
        app.revealRow(goal,up:false)
        goal.tap()
        goal.typeText(outcome)
        let done=app.buttons["Done"].firstMatch
        if done.exists && done.isHittable {done.tap()}
        let schedule=app.buttons["Schedule preparation"].firstMatch
        app.revealRow(schedule)
        XCTAssertTrue(schedule.isEnabled)
        XCTAssertEqual(goal.value as? String,outcome)
        // Submit close to the chosen minute, then close the app. No device
        // stays connected while the Sprite reads the changed assignment.
        RunLoop.current.run(until:selected.addingTimeInterval(30))
        XCTAssertLessThan(Date().timeIntervalSince(selected),38)
        schedule.tap()
        let waiting=app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Waiting for the workspace Sprite'")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout:14))
        app.terminate()
    }
    func testCheckTimedReadingsOnPhone() throws {
        let previous=try riverRevision("UPDATED_REVISION"),latest=try riverRevision("FINAL_REVISION")
        XCTAssertNotEqual(previous,latest)
        riverInbox()
        riverButton("Session "+finalRiverGoal)
        riverLabel("Box changed · v"+previous+" → v"+latest)
        riverLabel("Suggested deadline · "+finalRiverDate)
        riverLabel("Submission due "+finalRiverDate)
        XCTAssertFalse(app.buttons["Review deadline change"].exists)
        riverButton("Compare revisions",up:false)
        riverLabel("Submission due "+revisedDate)
        riverLabel("Submission due "+finalRiverDate)
        riverLabel(secondReading)
        riverLabel(sampleTimes)
        app.revealRow(app.buttons["Review affected task "+secondReading].firstMatch)
        app.terminate()
    }
    func testAcceptTimedReadingWordingOnPhone() throws {
        _=try riverRevision("FINAL_REVISION")
        riverInbox()
        riverButton("Session "+finalRiverGoal)
        updateRequirement(task:secondReading,old:secondReading,new:sampleTimes)
    }
    func testKeepTimedReadingsOnTablet() throws {
        _=try riverRevision("FINAL_REVISION")
        riverInbox()
        riverButton("Session "+finalRiverGoal)
        riverLabel("Suggested deadline · "+finalRiverDate)
        riverButton("Keep plan")
        app.revealRow(app.buttons["Link existing task "+sampleTimes].firstMatch)
        XCTAssertFalse(app.buttons["Review deadline change"].exists)
        app.terminate()
    }
    func testLinkScheduledReadingsOnTablet() throws {
        _=try riverRevision("FINAL_REVISION")
        savedRiverSession(goal:finalRiverGoal,deadline:finalRiverDate)
        riverButton("Link existing task "+sampleTimes)
        riverButton("Link this task")
        app.revealRow(app.buttons["Review deadline change"].firstMatch)
        XCTAssertFalse(app.buttons["Add project task"].exists)
        XCTAssertFalse(app.buttons["Schedule task"].exists)
        riverReminder()
        app.terminate()
    }
    private func checkDeadlineDay(_ day:String,identifier:String="session.deadline") {
        let field=app.descendants(matching:.any).matching(identifier:identifier).firstMatch
        app.revealRow(field)
        let words=field.label+" "+(field.value as? String ?? "")
        XCTAssertTrue(words.contains("Jan") && words.contains("2027"))
        XCTAssertTrue(words.range(of:"\\b"+day+"\\b",options:.regularExpression) != nil)
    }
    func testReviewTimedDeadlineOnPhone() throws {
        let latest=try riverRevision("FINAL_REVISION")
        savedRiverSession(goal:finalRiverGoal,deadline:finalRiverDate)
        checkDeadlineDay("8")
        riverButton("session.revisedDeadline")
        riverLabel(" · v"+latest)
        riverLabel("Submission due "+finalRiverDate)
        let bar=app.navigationBars["Source passage"].firstMatch
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout:10))
        riverButton("Review deadline change")
        let apply=app.buttons["Use "+finalRiverDate].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout:10))
        let change=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS '15 minutes before deadline'",revisedDate,finalRiverDate)).firstMatch
        XCTAssertTrue(change.exists)
        let cancel=app.buttons["Cancel"].firstMatch
        if cancel.exists && cancel.isHittable {
            cancel.tap()
        } else {
            // On iOS 26 the system presents a popover with a tap-away
            // backdrop. Dismiss at the opposite edge from its action.
            XCTAssertTrue(apply.isHittable)
            let top=apply.frame.midY>app.frame.midY
            let outside=app.coordinate(withNormalizedOffset:CGVector(dx:0.90,dy:top ? 0.14:0.87))
            guard !apply.frame.insetBy(dx:-20,dy:-20).contains(outside.screenPoint) else {
                return XCTFail("The confirmation covers the dismissal point.")
            }
            outside.tap()
        }
        XCTAssertTrue(apply.waitForNonExistence(timeout:10))
        checkDeadlineDay("8")
        app.terminate()
    }
    func testUseTimedDeadlineOnPhone() throws {
        _=try riverRevision("FINAL_REVISION")
        savedRiverSession(goal:finalRiverGoal,deadline:finalRiverDate)
        checkDeadlineDay("8")
        riverButton("Review deadline change")
        riverButton("Use "+finalRiverDate)
        XCTAssertTrue(app.buttons["Review deadline change"].firstMatch.waitForNonExistence(timeout:25))
        checkDeadlineDay("11")
        riverReminder()
        app.terminate()
    }
    func testOpenTimedReadingsOnTablet() throws {
        let latest=try riverRevision("FINAL_REVISION")
        savedRiverSession(goal:finalRiverGoal,deadline:finalRiverDate,savedDay:finalRiverDate)
        checkDeadlineDay("11")
        riverReminder()
        XCTAssertFalse(app.buttons["Review deadline change"].exists)
        riverButton("Open in Focus")
        let task=app.buttons["focus.task"].firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:14))
        XCTAssertTrue((task.value as? String)?.contains(sampleTimes)==true)
        checkDeadlineDay("11",identifier:"focus.deadline")
        riverButton("Open task passage")
        riverLabel(" · v"+latest)
        riverLabel(sampleTimes)
        app.terminate()
    }

    // A deadline can move while the requirement stays byte-for-byte
    // identical. Update just its citation, then check the saved day again.
    private var dateOnlyGoal:String {"Check the extension for sample times"}
    private var dateOnlyDay:String {"2027-01-13"}
    func testPrepareDateOnlyChangeOnTablet() throws {
        try scheduleUpdatedReadings(current:riverRevision("FINAL_REVISION"),outcome:dateOnlyGoal)
    }
    func testReviewSameRequirementOnPhone() throws {
        try reviewSameRequirement(previous:riverRevision("FINAL_REVISION"),latest:riverRevision("DATE_ONLY_REVISION"),
                                 goal:dateOnlyGoal,day:dateOnlyDay)
    }
    private func reviewSameRequirement(previous:String,latest:String,goal:String,day:String) {
        XCTAssertNotEqual(previous,latest)
        riverInbox()
        riverButton("Session "+goal)
        riverLabel("Box changed · v"+previous+" → v"+latest)
        riverButton("Compare revisions")
        riverLabel("Differences · 1")
        let action="Review matching requirement "+sampleTimes
        riverButton(action)
        let review=app.navigationBars["Review task"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout:10))
        riverLabel("Same passage in both versions")
        riverLabel("v"+previous+" → v"+latest)
        riverLabel("The new brief suggests "+day)
        XCTAssertFalse(app.buttons["Use revised wording"].exists)
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"Revised task title").firstMatch.exists)
        riverButton("Use current source")
        riverButton("Update source only")
        XCTAssertTrue(review.waitForNonExistence(timeout:24))
        let receipt=app.staticTexts["Task updated. Dates and reminders stayed the same."].firstMatch
        if !receipt.waitForExistence(timeout:6) {app.revealRow(receipt,up:false)}
        XCTAssertTrue(receipt.exists)
        XCTAssertFalse(app.buttons[action].exists)
        app.terminate()
    }
    func testKeepDateOnlyPlanOnTablet() throws {
        _=try riverRevision("DATE_ONLY_REVISION")
        riverInbox()
        riverButton("Session "+dateOnlyGoal)
        riverLabel("Suggested deadline · "+dateOnlyDay)
        riverButton("Keep plan")
        app.revealRow(app.buttons["Link existing task "+sampleTimes].firstMatch)
        app.terminate()
    }
    func testCheckNewDateWithoutMovingTaskOnTablet() throws {
        _=try riverRevision("DATE_ONLY_REVISION")
        savedRiverSession(goal:dateOnlyGoal,deadline:dateOnlyDay)
        riverButton("Link existing task "+sampleTimes)
        riverButton("Link this task")
        app.revealRow(app.buttons["Review deadline change"].firstMatch)
        checkDeadlineDay("11")
        riverReminder()
        XCTAssertFalse(app.buttons["Add project task"].exists)
        app.terminate()
    }

    // A source refresh must leave the existing calendar operation available
    // to undo. Only the invented extension is selected, never the other task.
    private var latestExtensionGoal:String {"Recheck the fieldwork extension"}
    func testApproveExtendedDayForUndoOnPhone() throws {
        _=try riverRevision("DATE_ONLY_REVISION")
        savedRiverSession(goal:dateOnlyGoal,deadline:dateOnlyDay,savedDay:finalRiverDate)
        checkDeadlineDay("11")
        riverButton("Review deadline change")
        let description=app.staticTexts.matching(NSPredicate(
            format:"label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS '15 minutes before deadline'",
            finalRiverDate,dateOnlyDay)).firstMatch
        XCTAssertTrue(description.waitForExistence(timeout:10))
        riverButton("Use "+dateOnlyDay)
        XCTAssertTrue(app.buttons["Review deadline change"].firstMatch.waitForNonExistence(timeout:25))
        let saved=app.staticTexts["Saved deadline · "+dateOnlyDay].firstMatch
        if !saved.waitForExistence(timeout:6) {app.revealRow(saved,up:false)}
        XCTAssertTrue(saved.exists)
        app.terminate()
    }
    func testPrepareExtensionForUndoOnTablet() throws {
        try scheduleUpdatedReadings(current:riverRevision("DATE_ONLY_REVISION"),outcome:latestExtensionGoal)
    }
    func testRefreshCitationWithCalendarUndoOnPhone() throws {
        try reviewSameRequirement(previous:riverRevision("DATE_ONLY_REVISION"),latest:riverRevision("UNDO_REVISION"),
                                 goal:latestExtensionGoal,day:"2027-01-14")
    }
    func testUndoExtendedDayFromCalendarOnTablet() throws {
        _=try riverRevision("UNDO_REVISION")
        // Wait for the new source before judging the calendar on this device.
        riverInbox()
        riverButton("Session "+latestExtensionGoal)
        riverLabel("Suggested deadline · 2027-01-14")
        riverButton("Close",up:false)
        navigationMenu("Calendar")
        let options="Options for "+sampleTimes
        let entry=app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS 'Due'",sampleTimes)).firstMatch
        app.revealRow(entry)
        guard entry.label.contains("Jan 13, 2027") else {return XCTFail("Expected the approved extension before undo.")}
        riverButton(options)
        riverButton("Undo last change")
        let old=app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS 'Jan 11, 2027'",sampleTimes)).firstMatch
        guard old.waitForExistence(timeout:20) else {
            app.swipeDown(velocity:.slow)
            app.swipeDown(velocity:.slow)
            return XCTFail("The calendar did not show the previous day after Undo.")
        }
        XCTAssertFalse(entry.label.contains("Jan 13, 2027"))
        app.terminate()
    }

    func testFindCurrentBoxRequirementAfterUndoOnPhone() throws {
        // The same phrase occurs in three retained Box revisions. The
        // project lookup must offer only today's authorized original.
        let latest=try riverRevision("UNDO_REVISION")
        let older=try ["FINAL_REVISION","DATE_ONLY_REVISION"].map{try riverRevision($0)}
        XCTAssertEqual(Set(older+[latest]).count,3)
        let response=ProcessInfo.processInfo.environment["CARRY_HANDOFF_RIVER_WORDS"]
        riverInbox(expected:response.map{first+second+" "+$0})
        riverButton("Session "+latestExtensionGoal)
        riverButton("Find project context")
        let input=app.descendants(matching:.any).matching(identifier:"Words to look up").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["Also search other projects"].exists)
        input.tap()
        input.typeText("time of each reading")
        let done=app.buttons["memory.done"].firstMatch
        if done.exists && done.isHittable {done.tap()}
        riverButton("Find exact words")
        let original=app.buttons["Open original · version "+latest].firstMatch
        // The current result must come into view without a manual swipe.
        XCTAssertTrue(original.wait(for:\.isHittable,toEqual:true,timeout:15))
        app.revealRow(original)
        for earlier in older {XCTAssertFalse(app.buttons["Open original · version "+earlier].exists)}
        XCTAssertEqual(app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Open original · version '")).count,1)
        original.tap()
        riverLabel(boxRiverFile)
        riverLabel(" · v"+latest)
        riverLabel(sampleTimes)
        riverLabel("This is the current version.")
        app.terminate()
    }

    // Exercise the same proposal and authorization path with typed words.
    // This uses an independent field note and makes no speech or vector call.
    private var fieldTitle:String {"Clarity after rain"}
    private var fieldText:String {"Why was the water cloudy?"}
    private var fieldAnswer:String {"Fine particles remain in the water after rain."}
    private var fieldEdit:String {fieldText+" "+fieldAnswer}
    private func fieldNote() {
        waitForText(fieldText)
        XCTAssertEqual(title.value as? String,fieldTitle)
        XCTAssertFalse(app.buttons["Sign in"].exists)
    }
    func testCreateFieldQuestionOnTablet() {
        if ProcessInfo.processInfo.environment["CARRY_HANDOFF_BLANK"] != "verified-empty" {
            riverNote()
            app.typeKey(.leftArrow,modifierFlags:[])
            app.typeKey("n",modifierFlags:.command)
        }
        // A new iPad draft opens directly on its Pencil page.
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:6) {back.tap()}
        XCTAssertTrue(editor.waitForExistence(timeout:10))
        XCTAssertTrue((editor.value as? String ?? "").isEmpty)
        XCTAssertTrue(title.wait(for:\.isHittable,toEqual:true,timeout:8))
        XCTAssertNotEqual(title.value as? String,"Riverside notes")
        title.tap()
        title.typeText(fieldTitle)
        editor.tap()
        editor.typeText(fieldText)
        waitForText(fieldText)
        save()
        fieldNote()
        app.terminate()
    }
    func testProposeCitedAnswerOnTablet() {
        fieldNote()
        navigationMenu("Voice answers for this note")
        let new=app.buttons["New voice answer"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout:10))
        let draft=app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS 'Draft'",fieldTitle)).firstMatch
        if draft.exists {
            draft.tap()
        } else {
            new.tap()
            riverLabel(fieldText)
            riverButton("Prepare answer")
        }
        let input=app.textFields.matching(NSPredicate(
            format:"placeholderValue == %@ OR label == %@ OR value == %@",
            "Type or correct your answer","Type or correct your answer",fieldAnswer)).firstMatch
        app.revealRow(input)
        if input.value as? String != fieldAnswer {
            XCTAssertTrue((input.value as? String ?? "").isEmpty || input.value as? String=="Type or correct your answer")
            input.tap()
            input.typeText(fieldAnswer)
            let done=app.buttons["Done"].firstMatch
            if done.exists && done.isHittable {done.tap()}
        }
        // SwiftUI drops the placeholder once the answer has content.
        let filled=app.textFields.matching(NSPredicate(format:"value == %@",fieldAnswer))
        XCTAssertTrue(filled.firstMatch.waitForExistence(timeout:6))
        XCTAssertEqual(filled.count,1)
        let selected=app.buttons["Check proposed citation"].firstMatch
        if ProcessInfo.processInfo.environment["CARRY_HANDOFF_CITATION"] != "saved" {
            riverButton("Check project sources")
            enterSiltQuery()
            riverLabel("Saved passage · exact match")
            openRiverOriginal(cite:true)
        }
        app.revealRow(selected)
        let remove=app.buttons["Remove proposed citation"].firstMatch
        app.revealRow(remove)
        XCTAssertTrue(remove.isEnabled)
        XCTAssertFalse(app.buttons["Apply approved edit"].exists)
        riverButton("Send to Review")
        app.revealRow(app.staticTexts[fieldText].firstMatch)
        app.revealRow(app.staticTexts[fieldEdit].firstMatch)
        XCTAssertFalse(app.buttons["Apply approved edit"].exists)
        app.terminate()
    }
    private func openSelectedCitation() {
        riverButton("Open answer citation")
        let bar=app.navigationBars["Source passage"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout:12))
        riverLabel("suspended silt")
        riverLabel(" · v1")
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout:10))
    }
    func testReviewCitedAnswerOnPhone() {
        riverInbox()
        let row="Decision Explanation · "+fieldTitle
        if !app.buttons[row].firstMatch.waitForExistence(timeout:8) {riverButton("Refresh decisions")}
        riverButton(row)
        openSelectedCitation()
        riverLabel(fieldText)
        riverLabel(fieldEdit)
        XCTAssertFalse(app.buttons["Apply approved edit"].exists)
        riverButton("Approve this version")
        riverButton("Apply approved edit")
        verifySavedAnswer(afterApply:true)
        app.terminate()
    }
    private func verifySavedAnswer(afterApply:Bool) {
        let apply=app.buttons["Apply approved edit"].firstMatch
        XCTAssertTrue(apply.waitForNonExistence(timeout:20))
        let outcome=app.staticTexts["Saved as a new revision."].firstMatch
        // The receipt precedes the action. After applying, the activity
        // history can fill the viewport and hide the earlier rows.
        app.revealRow(outcome,up:!afterApply)
        XCTAssertEqual(outcome.label,"Saved as a new revision.")
        XCTAssertFalse(apply.exists)
    }
    func testReadCitedDecisionOnPhone() {
        riverInbox()
        app.segmentedControls.buttons["Results"].firstMatch.tap()
        riverButton("Decision Explanation · "+fieldTitle)
        verifySavedAnswer(afterApply:false)
        riverButton("Result · "+fieldTitle+" · Revision 2")
        riverLabel(fieldEdit)
        riverLabel("Source for this answer")
        XCTAssertFalse(app.buttons["Apply approved edit"].exists)
        app.terminate()
    }
    func testReopenCitedFieldNoteOnTablet() {
        waitForText(fieldEdit)
        XCTAssertEqual(title.value as? String,fieldTitle)
        verifyCitedParagraph(fieldEdit)
        app.terminate()
    }
    private func verifyCitedParagraph(_ expected:String) {
        let sections=app.buttons["View full document"].firstMatch
        XCTAssertTrue(sections.waitForExistence(timeout:12))
        sections.tap()
        XCTAssertTrue(documentParagraphs.matching(NSPredicate(format:"value == %@",expected)).firstMatch.waitForExistence(timeout:10))
        let citation=app.descendants(matching:.any).matching(NSPredicate(
            format:"value == 'Source for this answer' OR label CONTAINS 'Source for this answer'")).firstMatch
        app.revealRow(citation)
        XCTAssertTrue(citation.isHittable)
        riverButton("Open cited revision 1")
        riverLabel(riverBrief+".txt")
        riverButton("Verify original")
        riverLabel("Verified original · Revision 1")
        riverLabel("suspended silt")
    }
}
#endif
