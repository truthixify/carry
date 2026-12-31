import XCTest

extension XCUIApplication {
    // Editor journeys must take the same explicit step as a returning reader.
    // Use the previous note, even when several notes have the same title.
    func openPreviousNoteIfListed(file:StaticString=#filePath,line:UInt=#line) {
        guard textFields["notes.search"].firstMatch.waitForExistence(timeout:3),
              !buttons["Create a note"].firstMatch.exists else {return}
        let labels=["Last opened","Dernière note ouverte","آخر ملاحظة فُتحت"]
        let row=buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'Open note ' AND value IN %@",labels as NSArray)).firstMatch
        if row.wait(for:\.isHittable,toEqual:true,timeout:2) {
            row.tap()
            return
        }
        // The last opened note may be much older than the visible rows.
        let today=buttons["Today"].firstMatch
        XCTAssertTrue(today.wait(for:\.isHittable,toEqual:true,timeout:4),file:file,line:line)
        today.tap()
        let resume=buttons["Continue note"].firstMatch
        XCTAssertTrue(resume.wait(for:\.isHittable,toEqual:true,timeout:5),file:file,line:line)
        resume.tap()
    }

    func launchResumingNote(file:StaticString=#filePath,line:UInt=#line) {
        launch()
        openPreviousNoteIfListed(file:file,line:line)
    }
}

#if targetEnvironment(simulator)
extension XCUIApplication {
    // A tablet may prepare a row below the sheet before it scrolls into
    // view. XCTest cannot safely hit-test that row outside its own form.
    func revealRow(_ element:XCUIElement,up:Bool=true,file:StaticString=#filePath,line:UInt=#line) {
        var towardEnd=up
        for step in 0...8 {
            if element.waitForExistence(timeout:1) {
                let rect=element.frame
                let form=collectionViews.containing(NSPredicate(format:"label == %@ AND identifier == %@",
                                                               element.label,element.identifier)).firstMatch
                let box=form.exists ? form.frame.insetBy(dx:0,dy:12):frame
                let center=CGPoint(x:rect.midX,y:rect.midY)
                if !rect.isEmpty,box.contains(center),element.isHittable {return}
                if !rect.isEmpty && !box.contains(center) {towardEnd=rect.midY>box.midY}
            }
            guard step<8 else {break}
            if towardEnd {swipeUp(velocity:.slow)} else {swipeDown(velocity:.slow)}
        }
        XCTFail("Control did not become reachable",file:file,line:line)
    }

    func pressNotificationRow(_ title:String,file:StaticString=#filePath,line:UInt=#line) {
        let app=self
        // One long swipe can put the requested row behind the small
        // phone sheet's navigation bar. Approach it in short steps.
        let row=app.buttons.matching(NSPredicate(format:"label == %@",title)).firstMatch
        for _ in 0..<8 {
            let sheet=app.navigationBars["Notifications"].firstMatch.frame
            let form=app.collectionViews.containing(NSPredicate(format:"label == %@",title)).firstMatch
            let bottom=form.exists ? form.frame.maxY:app.frame.maxY
            if row.exists,row.frame.midY>sheet.maxY+8,row.frame.midY<bottom-15,row.isHittable {
                row.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
                return
            }
            let down=row.exists && row.frame.midY<app.frame.midY
            let a=app.coordinate(withNormalizedOffset:CGVector(dx:0.46,dy:down ? 0.45:0.63))
            let b=app.coordinate(withNormalizedOffset:CGVector(dx:0.46,dy:down ? 0.63:0.45))
            a.press(forDuration:0.06,thenDragTo:b,withVelocity:.slow,thenHoldForDuration:0.2)
        }
        XCTFail("Notification action did not become reachable",file:file,line:line)
    }
}
#endif
