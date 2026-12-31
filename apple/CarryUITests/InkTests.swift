import XCTest

final class InkTests: XCTestCase {
    private let app = XCUIApplication()
    private var canvas: XCUIElement {
        app.descendants(matching:.any).matching(identifier:"Handwriting canvas").firstMatch
    }
    private func strokes(_ expected:Int, timeout:TimeInterval = 8, file:StaticString = #filePath, line:UInt = #line) {
        let condition = NSPredicate(format:"value == %@",expected==1 ? "1 stroke":"\(expected) strokes")
        let wait = XCTNSPredicateExpectation(predicate:condition,object:canvas)
        XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:timeout),.completed,
                       "Expected \(expected) strokes, canvas \(canvas.value ?? "missing")",file:file,line:line)
    }
    private func swipe(_ y:CGFloat) {
        let point = canvas.coordinate(withNormalizedOffset:CGVector(dx:0.23,dy:y))
        let end = canvas.coordinate(withNormalizedOffset:CGVector(dx:0.62,dy:y+0.18))
        point.press(forDuration:0.1,thenDragTo:end)
    }
    private func equation() {
        // Segmented 1 + 1 = 2. Each segment must remain an editable stroke.
        let segments:[(CGFloat,CGFloat,CGFloat,CGFloat)] = [
            (0.21,0.26,0.21,0.36), (0.29,0.31,0.38,0.31), (0.335,0.27,0.335,0.35),
            (0.46,0.26,0.46,0.36), (0.53,0.295,0.61,0.295), (0.53,0.325,0.61,0.325),
            (0.68,0.26,0.77,0.26), (0.77,0.26,0.68,0.36), (0.68,0.36,0.77,0.36),
        ]
        for (x,y,endX,endY) in segments {
            let point = canvas.coordinate(withNormalizedOffset:CGVector(dx:x,dy:y))
            let end = canvas.coordinate(withNormalizedOffset:CGVector(dx:endX,dy:endY))
            point.press(forDuration:0.05,thenDragTo:end)
        }
        strokes(segments.count)
        capture("Handwritten equation on paper")
    }

    private func capture(_ name:String) {
        let item = XCTAttachment(screenshot:app.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }
    func testChooseOneStrokeWithoutDraggingASelection() {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2){guest.tap()}
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2){back.tap()}
        XCTAssertFalse(app.buttons["Account & devices"].firstMatch.exists)
        func tap(_ name:String){
            let item=app.buttons[name].firstMatch
            XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:6),"Cannot reach "+name)
            item.tap()
        }
        tap("New note")
        if !canvas.waitForExistence(timeout:2){tap("Write")}
        strokes(0)
        if app.buttons["Draw with finger"].firstMatch.value as? String != "On" {tap("Draw with finger")}
        tap("Pen")
        swipe(0.26);strokes(1)
        swipe(0.55);strokes(2)
        if !app.buttons["Add page"].exists {tap("Paper and options")}
        tap("Add page");strokes(0)
        tap("Paper and options");tap("Previous page");strokes(2)
        tap("Paper and options");tap("Arrange selection")
        tap("Selection");tap("Choose items")
        let first=app.buttons["paper.stroke.0"].firstMatch
        let second=app.buttons["paper.stroke.1"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout:6))
        XCTAssertTrue(first.label.contains("Stroke 1"))
        XCTAssertTrue(second.label.contains("Stroke 2"))
        XCTAssertFalse(first.isSelected)
        second.tap()
        XCTAssertFalse(first.isSelected)
        XCTAssertTrue(second.wait(for:\.isSelected,toEqual:true,timeout:3))
        tap("paper.done");tap("Copy")
        tap("Choose sheet");tap("Page 2");tap("Paste");tap("Apply")
        strokes(1)
        app.terminate();app.launchResumingNote()
        strokes(1)
        tap("Paper and options");tap("Previous page");strokes(2)
        back.tap()
    }

    func testArrangeSelectionAcrossSheets() throws {
        continueAfterFailure=false
        app.launch()
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2) {back.tap()}
        app.buttons["New note"].firstMatch.tap()
        if !canvas.waitForExistence(timeout:2) {app.buttons["Write"].firstMatch.tap()}
        XCTAssertTrue(canvas.waitForExistence(timeout:6))
        if app.buttons["Draw with finger"].value as? String != "On" {app.buttons["Draw with finger"].tap()}
        swipe(0.33)
        strokes(1)
        let menu=app.buttons["Paper and options"]
        if !app.buttons["Add page"].exists {menu.tap()}
        app.buttons["Add page"].tap()
        strokes(0)
        menu.tap()
        app.buttons["Previous page"].tap()
        strokes(1)
        menu.tap()
        app.buttons["Arrange selection"].tap()
        app.buttons["Selection"].tap()
        app.buttons["Select all on page"].tap()
        app.buttons["Copy"].tap()
        app.buttons["Choose sheet"].tap()
        app.buttons["Page 2"].tap()
        app.buttons["Paste"].tap()
        app.buttons["Rotate"].tap()
        app.buttons["Undo"].firstMatch.tap()
        app.buttons["Apply"].tap()
        strokes(1)
        XCTAssertEqual(app.buttons["Notebook pages"].value as? String,"Page 2 of 2")
        menu.tap()
        app.buttons["Previous page"].tap()
        strokes(1)
    }

    func testPrivateHandwritingSearchIsOptional() throws {
        continueAfterFailure=false
        app.launch()
        let drafts=app.buttons["Open on-device drafts"].firstMatch
        if drafts.waitForExistence(timeout:2) {drafts.tap()}
        let back=app.buttons["Back to note"]
        if back.waitForExistence(timeout:2) {back.tap()}
        app.buttons["New note"].firstMatch.tap()
        if !canvas.waitForExistence(timeout:2) {app.buttons["Write"].tap()}
        XCTAssertTrue(canvas.waitForExistence(timeout:6))
        if app.buttons["Draw with finger"].value as? String != "On" {app.buttons["Draw with finger"].tap()}
        swipe(0.4)
        strokes(1)
        let menu=app.buttons["Paper and options"]
        menu.tap()
        app.buttons["Find handwriting"].tap()
        let start=app.buttons["Read handwriting on this device"]
        XCTAssertTrue(start.waitForExistence(timeout:5))
        XCTAssertFalse(app.segmentedControls.buttons["This project"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Discard readings"].exists)
        app.buttons["Done"].tap()
        strokes(1)
        menu.tap()
        app.buttons["Find handwriting"].tap()
        XCTAssertTrue(start.waitForExistence(timeout:4))
        start.tap()
        let clear=app.buttons["Discard readings"]
        XCTAssertTrue(clear.waitForExistence(timeout:15))
        clear.tap()
        XCTAssertTrue(start.waitForExistence(timeout:4))
        app.buttons["Done"].tap()
        strokes(1)
    }

    func testSaveEditableInkToFilesAndRestoreASeparatePage()throws {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2){guest.tap()}
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2){back.tap()}
        XCTAssertFalse(app.buttons["Account & devices"].firstMatch.exists)
        func tap(_ name:String,timeout:TimeInterval=7) {
            let button=app.buttons[name].firstMatch
            XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:timeout),"Could not reach "+name)
            button.tap()
        }
        tap("New note")
        if !canvas.waitForExistence(timeout:2){tap("Write")}
        strokes(0)
        if app.buttons["Draw with finger"].firstMatch.value as? String != "On" {tap("Draw with finger")}
        tap("Pen");swipe(0.32);strokes(1)
        tap("Paper and options");tap("Import & export");tap("Export pages")
        tap("Editable")
        XCTAssertFalse(app.buttons["Save to Files"].firstMatch.exists)
        tap("Preview copy")
        let visibleName=app.staticTexts["ink.filename"].firstMatch
        XCTAssertTrue(visibleName.waitForExistence(timeout:10))
        let name=visibleName.label
        XCTAssertNotNil(name.range(of:"^Handwritten pages [a-f0-9]{8}[.]carryink$",options:.regularExpression))
        tap("Save to Files")
        let save=app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout:10))
        let local=UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad":"On My iPhone"
        let target=app.descendants(matching:.any).matching(NSPredicate(format:"label == %@ OR identifier == %@",local,local)).firstMatch
        guard target.waitForExistence(timeout:6) else {return XCTFail("The local simulator folder is unavailable.")}
        if !app.navigationBars[local].firstMatch.exists && target.isHittable {target.tap()}
        XCTAssertTrue(target.exists)
        XCTAssertTrue(save.wait(for:\.isHittable,toEqual:true,timeout:6))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout:10))
        XCTAssertTrue(app.staticTexts["Copy saved to Files."].firstMatch.waitForExistence(timeout:10))
        tap("Close");strokes(1)
        tap("Paper and options");tap("Import & export");tap("Import editable pages")
        tap("Choose a Carry ink file")
        let item=app.cells.matching(NSPredicate(format:"label BEGINSWITH %@ OR identifier BEGINSWITH %@",name,name)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:10) && item.wait(for:\.isHittable,toEqual:true,timeout:5))
        item.tap()
        let open=app.buttons["Open"].firstMatch
        if open.waitForExistence(timeout:2),open.isEnabled {open.tap()}
        tap("Add pages to this note",timeout:12)
        strokes(1)
        let pages=app.buttons["Notebook pages"].firstMatch
        XCTAssertEqual(pages.value as? String,"Page 2 of 2")
        swipe(0.60);strokes(2)
        app.terminate();app.launchResumingNote()
        strokes(2)
        tap("Paper and options");tap("Previous page");strokes(1)
        XCTAssertEqual(pages.value as? String,"Page 1 of 2")
        back.tap()
    }

    func testMagnifiedWritingAndContinuousReadingKeepDistinctPlaces() {
        continueAfterFailure=false
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2){guest.tap()}
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2){back.tap()}
        XCTAssertFalse(app.buttons["Account & devices"].firstMatch.exists)
        func tap(_ name:String) {
            let button=app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:6),"Missing "+name)
            button.tap()
        }
        tap("New note")
        if !canvas.waitForExistence(timeout:2){tap("Write")}
        strokes(0)
        if app.buttons["Draw with finger"].firstMatch.value as? String != "On" {tap("Draw with finger")}
        tap("Pen");swipe(0.25);strokes(1)
        let menu=app.buttons["Paper and options"].firstMatch
        let zoom=menu.value as? String
        tap("Paper and options");tap("Drawing tools");tap("Magnify writing area")
        let map=app.descendants(matching:.any).matching(NSPredicate(format:"label == %@","Writing area on page")).firstMatch
        XCTAssertTrue(map.waitForExistence(timeout:5))
        XCTAssertNotEqual(menu.value as? String,zoom)
        let start=map.value as? String
        tap("Move right across paper");tap("Next writing line")
        XCTAssertNotNil(start)
        XCTAssertNotEqual(map.value as? String,start)
        swipe(0.35);strokes(2)
        tap("Return to previous view")
        XCTAssertTrue(map.waitForNonExistence(timeout:4))
        XCTAssertEqual(menu.value as? String,zoom)
        tap("Undo");strokes(1)
        tap("Redo");strokes(2)
        if !app.buttons["Add page"].firstMatch.exists {menu.tap()}
        tap("Add page");strokes(0)
        swipe(0.46);strokes(1)
        tap("Paper and options");tap("Previous page");strokes(2)
        tap("Notebook pages")
        tap("Read continuously")
        let pageTwo=app.buttons["reader.write.2"].firstMatch
        for _ in 0..<4 where !pageTwo.isHittable {app.swipeUp(velocity:.slow)}
        XCTAssertTrue(pageTwo.isHittable)
        pageTwo.tap()
        strokes(1)
        XCTAssertEqual(app.buttons["Notebook pages"].firstMatch.value as? String,"Page 2 of 2")
        tap("Paper and options");tap("Previous page");strokes(2)
        app.terminate();app.launchResumingNote()
        strokes(2)
        tap("Notebook pages");tap("Read continuously")
        XCTAssertTrue(pageTwo.wait(for:\.isHittable,toEqual:true,timeout:5))
        pageTwo.tap()
        strokes(1)
        back.tap()
    }

    func testPreviewSheetsBeforeExport() throws {
        continueAfterFailure=false
        app.launch()
        let back=app.buttons["Back to note"]
        if back.waitForExistence(timeout:2) {back.tap()}
        app.buttons["New note"].firstMatch.tap()
        if !canvas.waitForExistence(timeout:2) {app.buttons["Write"].tap()}
        XCTAssertTrue(canvas.waitForExistence(timeout:6))
        if app.buttons["Draw with finger"].value as? String != "On" {app.buttons["Draw with finger"].tap()}
        swipe(0.4)
        strokes(1)
        app.buttons["Paper and options"].tap()
        app.buttons["Import & export"].tap()
        app.buttons["Export pages"].tap()
        XCTAssertFalse(app.buttons["Save to Files"].exists)
        app.buttons["Preview copy"].tap()
        XCTAssertTrue(app.buttons["Save to Files"].waitForExistence(timeout:6))
        app.buttons["Change"].tap()
        app.buttons["PNG image"].tap()
        app.buttons["Preview copy"].tap()
        XCTAssertTrue(app.buttons["Save to Files"].waitForExistence(timeout:6))
        app.buttons["Close"].tap()
        strokes(1)
    }

    func testFavoriteShapeAndNamedPlaceReturn() throws {
        continueAfterFailure=false
        app.launch()
        let back=app.buttons["Back to note"]
        if back.waitForExistence(timeout:2) {back.tap()}
        app.buttons["New note"].firstMatch.tap()
        if !canvas.waitForExistence(timeout:2) {app.buttons["Write"].tap()}
        XCTAssertTrue(canvas.waitForExistence(timeout:5))
        if app.buttons["Draw with finger"].value as? String != "On" {app.buttons["Draw with finger"].tap()}
        app.buttons["Pen"].tap()
        let options=app.buttons["Ink color and width"]
        options.tap()
        app.buttons["Blue ink"].tap()
        app.buttons["4.5 points"].tap()
        if app.buttons["Save favorite pen"].exists {app.buttons["Save favorite pen"].tap()}
        app.buttons["Blue pen, 4.5 pt"].tap()
        swipe(0.24)
        strokes(1)
        let menu=app.buttons["Paper and options"]
        menu.tap()
        app.buttons["Drawing tools"].tap()
        app.buttons["Refine last stroke"].tap()
        app.buttons["Rectangle"].tap()
        app.buttons["Undo"].tap()
        strokes(1)
        menu.tap()
        app.buttons["Drawing tools"].tap()
        app.buttons["Magnify writing area"].tap()
        let zoom=menu.value as? String
        menu.tap()
        app.buttons["Bookmarks"].tap()
        let input=app.textFields["Bookmark name"]
        input.tap()
        input.typeText("North bank")
        app.buttons["Add bookmark"].tap()
        app.buttons["Done"].tap()
        if !app.buttons["Add page"].exists {menu.tap()}
        app.buttons["Add page"].tap()
        strokes(0)
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(canvas.waitForExistence(timeout:8))
        XCTAssertEqual(options.value as? String,"Blue, 4.5 points")
        menu.tap()
        app.buttons["Bookmarks"].tap()
        let row=app.buttons.containing(NSPredicate(format:"label CONTAINS 'North bank'")).firstMatch
        if row.exists {row.tap()}
        else {app.staticTexts["North bank"].tap()}
        strokes(1)
        XCTAssertEqual(menu.value as? String,zoom)
        options.tap()
        XCTAssertTrue(app.buttons["Blue pen, 4.5 pt"].waitForExistence(timeout:4))
    }

    func testConsultTypedTextWithoutLeavingTheSheet() throws {
        continueAfterFailure = false
        app.launch()
        let back = app.buttons["Back to note"]
        if back.waitForExistence(timeout:3) { back.tap() }
        app.buttons["New note"].firstMatch.tap()
        if back.waitForExistence(timeout:2) { back.tap() }
        let editor = app.textViews["Note text"]
        XCTAssertTrue(editor.waitForExistence(timeout:5))
        let paragraph = "The river bends at the north bank."
        editor.tap()
        editor.typeText(paragraph)
        app.buttons["Write"].tap()
        XCTAssertTrue(canvas.waitForExistence(timeout:5))
        XCTAssertFalse(editor.exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        if app.buttons["Draw with finger"].value as? String != "On" {
            app.buttons["Draw with finger"].tap()
        }
        app.buttons["Pen"].tap()
        equation()
        let menu = app.buttons["Paper and options"]
        menu.tap()
        app.buttons["Hide tools"].tap()
        XCTAssertTrue(app.buttons["Show tools"].waitForExistence(timeout:4))
        menu.tap()
        app.buttons["View typed text"].tap()
        XCTAssertTrue(app.staticTexts[paragraph].waitForExistence(timeout:4))
        app.buttons["Done"].tap()
        strokes(9)
        let picker = app.buttons["Notebook pages"]
        picker.tap()
        app.buttons["Options for page 1"].tap()
        app.buttons["Duplicate page"].tap()
        XCTAssertTrue(app.buttons["Options for page 2"].waitForExistence(timeout:4))
        app.buttons["Done"].tap()
        XCTAssertEqual(picker.value as? String,"Page 2 of 2")
        strokes(9)
        XCTAssertTrue(app.buttons["Show tools"].exists)
        XCTAssertFalse(app.buttons["Account & devices"].exists)
        app.buttons["Show tools"].tap()
        swipe(0.55)
        strokes(10)
        menu.tap()
        app.buttons["Fit page"].tap()
        strokes(10)
        menu.tap()
        app.buttons["Fit width"].tap()
        back.tap()
        XCTAssertTrue(editor.waitForExistence(timeout:4))
        XCTAssertEqual(editor.value as? String,paragraph)
        // Tap just beyond the last word on the line, outside the empty editor area.
        let start = editor.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0))
        start.withOffset(CGVector(dx:0,dy:11)).tap()
        capture("Text caret after returning from paper")
        editor.typeText(" Nearby trees.")
        XCTAssertEqual(editor.value as? String,paragraph + " Nearby trees.")
        app.buttons["Write"].tap()
        strokes(10)
        XCTAssertEqual(picker.value as? String,"Page 2 of 2")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        menu.tap()
        app.buttons["Previous page"].tap()
        strokes(9)
        back.tap()
        XCTAssertTrue(editor.waitForExistence(timeout:4))
        XCTAssertEqual(editor.value as? String,paragraph + " Nearby trees.")
    }

    func testFocusAndRecoverPages() throws {
        continueAfterFailure = false
        app.launch()
        let back = app.buttons["Back to note"]
        if back.waitForExistence(timeout:3) { back.tap() }
        app.buttons["New note"].firstMatch.tap()
        if !canvas.waitForExistence(timeout:2) { app.buttons["Write"].tap() }
        XCTAssertTrue(canvas.waitForExistence(timeout:6))
        let more = app.buttons["Paper and options"]
        more.tap()
        app.buttons["Hide tools"].tap()
        XCTAssertTrue(back.exists)
        XCTAssertFalse(app.buttons["Pen"].exists)
        XCTAssertTrue(app.buttons["Notebook pages"].exists)
        app.buttons["Show tools"].tap()
        XCTAssertTrue(app.buttons["Pen"].waitForExistence(timeout:3))
        if app.buttons["Draw with finger"].value as? String != "On" { app.buttons["Draw with finger"].tap() }
        swipe(0.18)
        strokes(1)
        if !app.buttons["Add page"].exists { more.tap() }
        app.buttons["Add page"].tap()
        strokes(0)
        app.buttons["Notebook pages"].tap()
        app.buttons["Options for page 1"].tap()
        app.buttons["Rename page"].tap()
        let input = app.textFields["Page name"]
        input.tap()
        input.typeText("North bank")
        app.buttons["Save"].tap()
        app.buttons["Options for page 1"].tap()
        app.buttons["Move down"].tap()
        app.buttons["Options for page 2"].tap()
        app.buttons["Remove page"].tap()
        app.buttons["Remove page"].tap()
        XCTAssertTrue(app.buttons["Restore page"].waitForExistence(timeout:4))
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(canvas.waitForExistence(timeout:10))
        strokes(0)
        app.buttons["Notebook pages"].tap()
        app.buttons["Restore page"].tap()
        app.buttons["Done"].tap()
        strokes(1)
        XCTAssertEqual(app.buttons["Notebook pages"].value as? String,"Page 2 of 2")
        back.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS 'North bank'")).firstMatch.waitForExistence(timeout:4))
        app.buttons["Write"].tap()
        strokes(1)
    }

    func testNamedPagesRecoverOrderPaperAndEditableCopies() {
        continueAfterFailure = false
        app.launch()
        let back = app.buttons["Back to note"]
        if back.waitForExistence(timeout:2) { back.tap() }
        app.buttons["New note"].firstMatch.tap()
        if !canvas.waitForExistence(timeout:2) { app.buttons["Write"].tap() }
        let picker = app.buttons["Notebook pages"]
        let more = app.buttons["Paper and options"]
        let touch = app.buttons["Draw with finger"]
        if touch.value as? String != "On" { touch.tap() }
        let names = ["North bank","River mouth","Low tide"]
        let papers = ["Ruled","Grid","Dotted"]
        func page(_ number:Int) -> XCUIElement { app.buttons["Open page \(number)"] }
        func menu(_ number:Int) -> XCUIElement { app.buttons["Options for page \(number)"] }
        func check(_ number:Int, _ source:Int) {
            let row = page(number)
            XCTAssertTrue(row.waitForExistence(timeout:5))
            XCTAssertEqual(row.label,names[source])
            XCTAssertEqual(row.value as? String,"\(number) of 4, \(papers[source]), Preview ready")
        }
        for i in names.indices {
            if i>0 {
                if !app.buttons["Add page"].exists { more.tap() }
                app.buttons["Add page"].tap()
                more.tap()
                app.buttons["Paper"].tap()
                app.buttons[papers[i]].tap()
            }
            app.buttons["Pen"].tap()
            strokes(0)
            for line in 0...i { swipe(0.15+CGFloat(line)*0.2) }
            strokes(i+1)
            picker.tap()
            menu(i+1).tap()
            app.buttons["Rename page"].tap()
            let input = app.textFields["Page name"]
            input.tap()
            input.typeText(names[i])
            app.buttons["Save"].tap()
            XCTAssertEqual(page(i+1).label,names[i])
            app.buttons["Done"].tap()
        }
        picker.tap()
        menu(1).tap()
        app.buttons["Move down"].tap()
        menu(3).tap()
        app.buttons["Duplicate page"].tap()
        check(4,2)
        menu(2).tap()
        app.buttons["Remove page"].tap()
        app.buttons["Remove page"].tap()
        XCTAssertTrue(app.buttons["Restore page"].waitForExistence(timeout:6))
        app.buttons["Restore page"].tap()
        app.buttons["Done"].tap()
        strokes(1)
        XCTAssertEqual(picker.value as? String,"Page 2 of 4")
        app.terminate()
        app.launchResumingNote()
        strokes(1,timeout:12)
        XCTAssertEqual(picker.value as? String,"Page 2 of 4")
        picker.tap()
        check(1,1)
        check(2,0)
        check(3,2)
        check(4,2)
        capture("Recovered notebook pages")
        page(4).tap()
        strokes(3)
        if touch.value as? String != "On" { touch.tap() }
        swipe(0.68)
        strokes(4)
        picker.tap()
        page(3).tap()
        strokes(3)
        picker.tap()
        page(1).tap()
        strokes(2)
    }

    func testGridZoomPanAndFitKeepTheOriginalMarks() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let back = app.buttons["Back to note"]
        if back.waitForExistence(timeout:2) { back.tap() }
        app.buttons["New note"].firstMatch.tap()
        if !canvas.waitForExistence(timeout:2) { app.buttons["Write"].tap() }
        #if targetEnvironment(simulator)
        // A reused simulator can consume its first hardware key when attaching
        // XCTest's keyboard. Attach it before drawing, without invoking a command.
        app.typeKey(.leftArrow,modifierFlags:[])
        #endif
        strokes(0)
        let more = app.buttons["Paper and options"]
        let touch = app.buttons["Draw with finger"]
        more.tap()
        app.buttons["Paper"].tap()
        app.buttons["Grid"].tap()
        more.tap()
        app.buttons["Fit page"].tap()
        if touch.value as? String != "On" { touch.tap() }
        app.buttons["Pen"].tap()
        let size = canvas.frame.size
        let scale = min(size.width/768,size.height/1024)
        let origin = canvas.coordinate(withNormalizedOffset:.zero)
        func coordinate(_ x:CGFloat,_ y:CGFloat) -> XCUICoordinate {
            origin.withOffset(CGVector(dx:(size.width-768*scale)/2+x*scale,
                                       dy:(size.height-1024*scale)/2+y*scale))
        }
        for (x,y) in [(312,384),(456,552)] {
            let start = coordinate(CGFloat(x-16),CGFloat(y-9))
            start.press(forDuration:0.06,thenDragTo:coordinate(CGFloat(x+16),CGFloat(y+9)))
        }
        strokes(2)
        func snapshot(_ name:String) {
            let item = XCTAttachment(screenshot:canvas.screenshot())
            item.name = "Grid " + name
            item.lifetime = .keepAlways
            add(item)
        }
        func zoom() -> Int {
            let label = more.value as? String ?? ""
            return Int(label.prefix(while:{ $0.isNumber })) ?? 0
        }
        let fitted = zoom()
        XCTAssertGreaterThan(fitted,0)
        snapshot("fitted")
        touch.tap()
        canvas.pinch(withScale:2.25,velocity:1.2)
        strokes(2)
        snapshot("zoomed")
        XCTAssertGreaterThan(zoom(),fitted+10)
        let center = canvas.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        center.press(forDuration:0.08,thenDragTo:center.withOffset(CGVector(dx:-32,dy:-36)),
                     withVelocity:.slow,thenHoldForDuration:0.45)
        strokes(2)
        snapshot("panned")
        let enlarged = zoom()
        more.tap()
        app.buttons["Zoom out"].tap()
        XCTAssertLessThan(zoom(),enlarged-5)
        more.tap()
        app.buttons["Zoom in"].tap()
        XCTAssertEqual(zoom(),enlarged,accuracy:1)
        XCTAssertTrue(app.buttons["Zoom in"].waitForNonExistence(timeout:4))
        strokes(2)
        touch.tap()
        canvas.pinch(withScale:0.55,velocity:-1.2)
        strokes(2)
        XCTAssertLessThan(zoom(),enlarged-5)
        touch.tap()
        XCTAssertEqual(touch.value as? String,"Off")
        func rotate(_ orientation:UIDeviceOrientation) {
            XCUIDevice.shared.orientation = orientation
            let settled = NSPredicate { _,_ in
                let frame = self.canvas.frame
                return (frame.width > frame.height) == orientation.isLandscape && more.isHittable
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:settled,object:nil)],timeout:6),.completed)
        }
        rotate(.landscapeLeft)
        more.tap()
        app.buttons["Fit page"].tap()
        strokes(2)
        snapshot("landscape")
        XCTAssertTrue(app.buttons["Pen"].isHittable && app.buttons["Lasso"].isHittable)
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        app.typeKey("z",modifierFlags:.command)
        strokes(1)
        app.typeKey("z",modifierFlags:[.shift,.command])
        strokes(2)
        let landscape = zoom()
        app.typeKey("=",modifierFlags:.command)
        strokes(2)
        XCTAssertGreaterThan(zoom(),landscape+5)
        app.typeKey("-",modifierFlags:.command)
        strokes(2)
        XCTAssertEqual(zoom(),landscape,accuracy:1)
        more.tap()
        app.buttons["Fit width"].tap()
        XCTAssertTrue(app.buttons["Notebook pages"].isHittable)
        rotate(.portrait)
        more.tap()
        app.buttons["Fit page"].tap()
        strokes(2)
        snapshot("restored")
        XCTAssertEqual(zoom(),fitted,accuracy:1)
        app.typeKey("=",modifierFlags:.command)
        strokes(2)
        XCTAssertGreaterThan(zoom(),fitted+5)
        app.typeKey("0",modifierFlags:.command)
        strokes(2)
        XCTAssertEqual(zoom(),fitted,accuracy:1)

        // Keep an off-center view. Another sheet has its own fit preference.
        canvas.pinch(withScale:2.25,velocity:1.2)
        strokes(2)
        let middle = canvas.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        middle.press(forDuration:0.08,thenDragTo:middle.withOffset(CGVector(dx:-32,dy:-36)),
                     withVelocity:.slow,thenHoldForDuration:0.45)
        strokes(2)
        let savedZoom = zoom()
        XCTAssertGreaterThan(savedZoom,fitted+10)
        snapshot("bookmark")
        if !app.buttons["Add page"].exists { more.tap() }
        app.buttons["Add page"].tap()
        strokes(0)
        more.tap()
        app.buttons["Fit page"].tap()
        strokes(0)
        XCTAssertEqual(zoom(),fitted,accuracy:1)
        more.tap()
        app.buttons["Previous page"].tap()
        strokes(2)
        XCTAssertEqual(zoom(),savedZoom,accuracy:1)
        snapshot("returned")
        app.terminate()
        app.launchResumingNote()
        strokes(2)
        XCTAssertEqual(zoom(),savedZoom,accuracy:1)
        snapshot("reopened")
        more.tap()
        app.buttons["Next page"].tap()
        strokes(0)
        XCTAssertEqual(zoom(),fitted,accuracy:1)
    }

    func testTouchWritingOnPaperAndRelaunch() throws {
        continueAfterFailure = false
        app.launch()
        let back = app.buttons["Back to note"]
        if back.waitForExistence(timeout:2) { back.tap() }
        let write = app.buttons["Write"]
        XCTAssertTrue(write.waitForExistence(timeout:12))
        app.buttons["New note"].firstMatch.tap()
        if !canvas.waitForExistence(timeout:1) { write.tap() }
        XCTAssertTrue(canvas.waitForExistence(timeout:6))
        strokes(0)
        XCTAssertTrue(back.exists)
        XCTAssertFalse(app.staticTexts["On this device"].exists)
        XCTAssertFalse(app.textViews["Note text"].exists)
        XCTAssertFalse(app.buttons["Account & devices"].exists)
        XCTAssertFalse(app.buttons["New note"].exists)
        XCTAssertFalse(app.buttons["Sign in"].exists)
        capture("Writing page before first stroke")
        let touch = app.buttons["Draw with finger"]
        if UIDevice.current.userInterfaceIdiom == .pad {
            swipe(0.18)
            strokes(0)
        }
        if touch.value as? String != "On" { touch.tap() }
        app.buttons["Pen"].tap()
        swipe(0.32)
        strokes(1)
        app.buttons["Highlighter"].tap()
        swipe(0.50)
        strokes(2)
        app.buttons["Undo"].tap()
        strokes(1)
        app.buttons["Redo"].tap()
        strokes(2)
        capture("Two editable strokes")
        back.tap()
        let editor = app.textViews["Note text"]
        XCTAssertTrue(editor.waitForExistence(timeout:4))
        editor.tap()
        editor.typeText("The river flows west.")
        XCTAssertEqual(editor.value as? String,"The river flows west.")
        write.tap()
        strokes(2)
        if !app.buttons["Add page"].exists { app.buttons["Paper and options"].tap() }
        app.buttons["Add page"].tap()
        strokes(0)
        app.buttons["Paper and options"].tap()
        app.buttons["Paper"].tap()
        app.buttons["Grid"].tap()
        XCTAssertEqual(touch.value as? String,"On")
        app.buttons["Pen"].tap()
        swipe(0.26)
        strokes(1)
        XCUIDevice.shared.orientation = .landscapeLeft
        strokes(1)
        capture("Landscape writing page")
        app.buttons["Paper and options"].tap()
        app.buttons["Previous page"].tap()
        strokes(2)
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchResumingNote()
        XCTAssertTrue(canvas.waitForExistence(timeout:12))
        strokes(2)
        app.buttons["Paper and options"].tap()
        app.buttons["Next page"].tap()
        strokes(1)
        capture("Grid after restart")
        back.tap()
        XCTAssertEqual(editor.value as? String,"The river flows west.")
    }
}
