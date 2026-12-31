import XCTest

final class DeliveryTests:XCTestCase {
    let app=XCUIApplication()
    let system=XCUIApplication(bundleIdentifier:"com.apple.springboard")
    private func tap(_ button:String,file:StaticString=#filePath,line:UInt=#line) {
        let item=app.buttons[button].firstMatch
        if !item.wait(for:\.isHittable,toEqual:true,timeout:2) {
            for _ in 0..<3 where !item.exists || !item.isHittable {app.swipeUp()}
        }
        XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:4),file:file,line:line)
        item.tap()
    }
    private func openInbox() {
        continueAfterFailure=false
        app.launch()
        let guest=app.buttons["Open on-device drafts"].firstMatch
        if guest.waitForExistence(timeout:2) {guest.tap()}
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:1){back.tap()}
        if app.buttons["Today"].firstMatch.waitForExistence(timeout:1) {
            tap("Today");tap("Today notifications")
        } else {
            let sidebar=app.buttons["Show Sidebar"].firstMatch
            if !app.buttons["Notifications"].firstMatch.waitForExistence(timeout:2),sidebar.exists {sidebar.tap()}
            tap("Notifications")
        }
        XCTAssertTrue(app.navigationBars["Notifications"].waitForExistence(timeout:6))
    }
    private func openDelivery() {
        openInbox()
        tap(UIDevice.current.userInterfaceIdiom == .pad ? "On this iPad":"On this iPhone")
    }

    func testReviewCalendarDeliveryWithoutSavingOrRequestingPermission() {
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        let picker=app.buttons["delivery.mode.calendar"].firstMatch
        let review=app.buttons["Review settings"].firstMatch
        let preview=app.descendants(matching:.any).matching(identifier:"delivery.preview.calendar").firstMatch
        func settings(){
            openInbox()
            XCTAssertFalse(app.buttons["Account & devices"].exists)
            tap("Delivery preferences")
            app.revealRow(picker)
        }
        settings()
        let original=picker.label
        let newMode=original.contains("Inbox only") ? "When due":"Inbox only"
        picker.tap()
        tap(newMode)
        XCTAssertTrue(picker.label.contains(newMode))
        app.revealRow(review)
        review.tap()
        let title=app.navigationBars["Review settings"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout:6))
        app.revealRow(preview)
        XCTAssertTrue(preview.label.contains("Classes and study blocks"))
        XCTAssertTrue(preview.label.contains(newMode))
        XCTAssertFalse(system.alerts.firstMatch.exists)
        let save=app.buttons["Save preferences"].firstMatch
        app.revealRow(save)
        XCTAssertTrue(save.isEnabled)
        title.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout:6))
        app.terminate()
        settings()
        XCTAssertEqual(picker.label,original)
        XCTAssertFalse(system.alerts.firstMatch.exists)
    }
    private func reveal(_ oneOf:[String]) {
        for _ in 0..<6 {
            for label in oneOf {
                let row=app.buttons[label].firstMatch
                if row.exists && row.isHittable {return}
            }
            let first=app.coordinate(withNormalizedOffset:CGVector(dx:0.46,dy:0.63))
            let last=app.coordinate(withNormalizedOffset:CGVector(dx:0.46,dy:0.45))
            first.press(forDuration:0.06,thenDragTo:last,withVelocity:.slow,thenHoldForDuration:0.2)
        }
    }
    private func permission(_ name:String) {
        reveal([name,name=="Allow alarms" ? "Test alarm":"Test reminder"])
        if app.buttons[name].firstMatch.waitForExistence(timeout:2) {
            tap(name);tap("Continue")
            let alert=system.alerts.firstMatch
            if alert.waitForExistence(timeout:5) {
                // Require the main app's exact quoted display name in the system sheet.
                let title=alert.staticTexts.matching(NSPredicate(format:"label MATCHES %@",".*[“\"«]Carry[”\"»].*")).firstMatch
                XCTAssertTrue(title.exists)
                let allow=alert.buttons["Allow"].firstMatch
                XCTAssertTrue(allow.waitForExistence(timeout:3));allow.tap()
            }
        }
    }
    func testOneMorningKeepsTheRestOfTheWeek() {
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        // Only an explicitly supplied synthetic label can resume a run
        // interrupted after creating its own reminder.
        continueAfterFailure=false
        let prior=ProcessInfo.processInfo.environment["CARRY_MORNING_FIXTURE"]
        let marker=prior ?? "Quay "+String(UUID().uuidString.prefix(5))
        XCTAssertNotNil(marker.range(of:"^Quay [A-F0-9]{5}$",options:.regularExpression))
        let field=app.textFields["Alert label"].firstMatch
        func setLabel(_ name:String) {
            XCTAssertTrue(field.waitForExistence(timeout:5))
            tap("Clear label")
            field.tap()
            field.typeText(name+"\n")
            XCTAssertEqual(field.value as? String,name)
        }
        func save() {
            let review=app.buttons["Review schedule"].firstMatch
            app.revealRow(review)
            XCTAssertTrue(review.isEnabled)
            review.tap()
            tap("Save schedule")
            XCTAssertTrue(field.waitForNonExistence(timeout:5))
        }
        func schedule(_ title:String)->XCUIElement {
            app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label BEGINSWITH %@ AND label CONTAINS %@ AND label CONTAINS %@",
                "schedule.row.","Morning plan Quay ",String(marker.suffix(5)),title)).firstMatch
        }
        func expand(_ title:String) {
            let item=schedule(title)
            app.revealRow(item)
            if !app.buttons["Check this occurrence"].firstMatch.exists {item.tap()}
            XCTAssertTrue(app.buttons["Check this occurrence"].firstMatch.waitForExistence(timeout:4))
        }
        openInbox()
        XCTAssertFalse(app.buttons["Account & devices"].exists)
        if prior==nil {
            tap("New schedule");tap("Morning plan")
            setLabel("Morning plan "+marker)
            save()
        }
        expand("Morning plan")
        app.pressNotificationRow("Edit this date")
        XCTAssertTrue(app.descendants(matching:.any)["schedule.scope.day"].firstMatch.waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["Days"].firstMatch.exists)
        setLabel("Morning plan "+marker+" Ferry")
        save()
        openInbox()
        expand("Ferry")
        app.pressNotificationRow("Check this occurrence")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS 'Ferry'",marker)).firstMatch.waitForExistence(timeout:5))
        app.pressNotificationRow("Skip this occurrence")
        expand("Morning plan")
        XCTAssertFalse(schedule("Morning plan").label.contains("Ferry"))
        app.pressNotificationRow("Edit from this date")
        XCTAssertTrue(field.waitForExistence(timeout:5))
        XCTAssertFalse((field.value as? String)?.contains("Ferry") ?? true)
        setLabel("Morning plan "+marker+" Tide")
        save()
        expand("Tide")
        app.pressNotificationRow("Cancel schedule")
        tap("Cancel entire schedule")
        XCTAssertTrue(schedule("Tide").waitForNonExistence(timeout:6))
    }

    func testEveningBriefOpensExactCalendarTaskAndRecountsOnReturn() {
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        continueAfterFailure=false
        let env=ProcessInfo.processInfo.environment
        let prior=env["CARRY_BRIEF_FIXTURE"]
        let marker=prior ?? "Reef "+String(UUID().uuidString.prefix(5))
        XCTAssertNotNil(marker.range(of:"^Reef [A-F0-9]{5}$",options:.regularExpression))
        let title="Review "+marker
        let label="Evening "+marker
        let schedule=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label BEGINSWITH %@",
            "schedule.row.",label)).firstMatch
        let link=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label CONTAINS %@",
            "brief.entry.",title)).firstMatch
        let header=app.navigationBars["Calendar"].firstMatch
        let complete=app.buttons["Complete "+title].firstMatch
        let reopen=app.buttons["Reopen "+title].firstMatch
        func expand() {
            app.revealRow(schedule)
            if !app.buttons["Check this occurrence"].firstMatch.exists {schedule.tap()}
            XCTAssertTrue(app.buttons["Check this occurrence"].firstMatch.waitForExistence(timeout:4))
        }
        if prior==nil {
            app.launch()
            let guest=app.buttons["Open on-device drafts"].firstMatch
            if guest.waitForExistence(timeout:2) {guest.tap()}
            app.openPreviousNoteIfListed()
            let back=app.buttons["Back to note"].firstMatch
            if back.waitForExistence(timeout:1) {back.tap()}
            XCTAssertTrue(app.textViews["Note text"].firstMatch.waitForExistence(timeout:6))
            XCTAssertFalse(app.buttons["Account & devices"].exists)
            app.typeKey(.leftArrow,modifierFlags:[])
            app.typeKey("k",modifierFlags:[.command,.option])
            XCTAssertTrue(header.waitForExistence(timeout:6))
            let day=app.segmentedControls.buttons["Day"].firstMatch
            XCTAssertTrue(day.wait(for:\.isHittable,toEqual:true,timeout:4))
            day.tap()
            XCTAssertTrue(day.isSelected)
            let today=app.collectionViews.buttons["Today"].firstMatch
            XCTAssertTrue(today.wait(for:\.isHittable,toEqual:true,timeout:4))
            today.tap()
            let weekday=Calendar.current.component(.weekday,from:Date())
            let offset=weekday==6 ? 3:weekday==7 ? 2:1
            for _ in 0..<offset {tap("Next period")}
            tap("New calendar entry")
            let field=app.descendants(matching:.any).matching(identifier:"Calendar title").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout:6))
            field.tap();field.typeText(title)
            tap("Save")
            if app.buttons["Save changes"].firstMatch.waitForExistence(timeout:1) {tap("Save changes")}
            XCTAssertTrue(field.waitForNonExistence(timeout:5))
            app.revealRow(complete)
        }
        openInbox()
        XCTAssertFalse(app.buttons["Account & devices"].exists)
        if prior==nil || env["CARRY_BRIEF_STAGE"]=="entry" {
            tap("New schedule");tap("Evening review")
            let field=app.textFields["Alert label"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout:5))
            tap("Clear label")
            field.tap();field.typeText(label+"\n")
            XCTAssertEqual(field.value as? String,label)
            let review=app.buttons["Review schedule"].firstMatch
            app.revealRow(review);review.tap()
            tap("Save schedule")
            XCTAssertTrue(field.waitForNonExistence(timeout:5))
        }
        expand()
        app.pressNotificationRow("Check this occurrence")
        if env["CARRY_BRIEF_STAGE"] != "completed" {
            app.revealRow(link)
            XCTAssertTrue(link.label.contains("Choose a next step"))
            link.tap()
            XCTAssertTrue(header.waitForExistence(timeout:6))
            app.revealRow(complete);complete.tap()
            XCTAssertTrue(reopen.waitForExistence(timeout:5))
            let back=app.buttons["Return to notifications"].firstMatch
            app.revealRow(back);back.tap()
        }
        XCTAssertTrue(app.navigationBars["Notifications"].firstMatch.waitForExistence(timeout:5))
        let summary=app.descendants(matching:.any).matching(identifier:"brief.completed").firstMatch
        app.revealRow(summary)
        XCTAssertTrue(summary.label.contains("Completed"))
        XCTAssertGreaterThan(Int(summary.value as? String ?? "") ?? 0,0)
        XCTAssertFalse(link.exists)
        let all=app.buttons["All notifications"].firstMatch
        app.revealRow(all,up:false)
        all.tap()
        expand()
        app.pressNotificationRow("Cancel schedule")
        tap("Cancel entire schedule")
        XCTAssertTrue(schedule.waitForNonExistence(timeout:6))
    }

    func testQuietDeliveryStaysOnThisDeviceAfterRelaunch() {
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        let toggle=app.switches["delivery.local.quiet"].firstMatch
        let sound=app.switches["delivery.local.sound"].firstMatch
        func showPreferences() {
            openDelivery()
            XCTAssertFalse(app.buttons["Account & devices"].exists)
            app.revealRow(toggle)
            XCTAssertTrue(sound.waitForExistence(timeout:4))
        }
        func setQuiet(_ on:Bool) {
            toggle.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.5)).tap()
            let correct=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",on ? "1":"0"),object:toggle)
            XCTAssertEqual(XCTWaiter.wait(for:[correct],timeout:5),.completed)
            XCTAssertEqual(sound.isEnabled,!on)
        }
        showPreferences()
        let before=toggle.value as? String
        XCTAssertTrue(["0","1"].contains(before ?? ""))
        let initialSound=sound.value as? String
        setQuiet(before=="0")
        app.terminate()
        showPreferences()
        XCTAssertEqual(toggle.value as? String,before=="0" ? "1":"0")
        XCTAssertEqual(sound.isEnabled,before=="1")
        setQuiet(before=="1")
        XCTAssertEqual(sound.value as? String,initialSound)
    }

    func testLocalRequestAndForegroundCallback() {
        openDelivery()
        permission("Allow reminders")
        reveal(["Test reminder"])
        tap("Test reminder");tap("Schedule in 20 seconds")
        let status=app.staticTexts["Reminder test result"].firstMatch
        XCTAssertTrue(status.wait(for:\.label,toEqual:"Test scheduled on device",timeout:10))
        XCTAssertTrue(status.wait(for:\.label,toEqual:"App received the test",timeout:35))
        reveal(["Clear test"]);tap("Clear test")
        XCTAssertTrue(status.waitForNonExistence(timeout:4))
    }
    func testNativeAlarmScheduleThenCancelBeforeItRings() {
        openDelivery()
        permission("Allow alarms")
        reveal(["Test alarm"])
        tap("Test alarm");tap("Schedule in 20 seconds")
        let status=app.staticTexts["Alarm test result"].firstMatch
        XCTAssertTrue(status.wait(for:\.label,toEqual:"Test scheduled on device",timeout:10))
        reveal(["Clear test"]);tap("Clear test")
        XCTAssertTrue(status.waitForNonExistence(timeout:4))
        let count=app.staticTexts["Device request count"].firstMatch
        for _ in 0..<4 where !count.exists || !count.isHittable {app.swipeUp()}
        XCTAssertTrue(count.wait(for:\.label,toEqual:"0 requests confirmed on this device.",timeout:5))
    }
}
