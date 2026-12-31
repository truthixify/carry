#if targetEnvironment(simulator) && !CARRY_RECOVERY
import XCTest

// Use one disposable hosted account after testCreateOnPhone. Each method
// starts in the regular simulator app. No credentials belong in Carry.
extension HandoffTests {
    private var pier:String {"Pier reading"}
    private var olderPhone:XCUIElement {
        app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH 'delivery.previous.'")).firstMatch
    }
    private var confirmedReminder:XCUIElement {
        app.descendants(matching:.any).matching(identifier:"delivery.confirmed.reminder").firstMatch
    }
    private var morningRow:XCUIElement {
        app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'schedule.row.' AND label BEGINSWITH %@",pier)).firstMatch
    }

    private func noticeButton(_ title:String)->XCUIElement {app.buttons[title].firstMatch}
    private func pressNotice(_ title:String,file:StaticString=#filePath,line:UInt=#line) {
        let item=noticeButton(title)
        XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:10),file:file,line:line)
        XCTAssertTrue(item.wait(for:\.isEnabled,toEqual:true,timeout:15),file:file,line:line)
        item.tap()
    }
    private func openHostedNotices() {
        waitForText(first)
        waitForRevision(1,by:"iPhone")
        XCTAssertFalse(app.webViews.firstMatch.exists)
        if UIDevice.current.userInterfaceIdiom == .phone {
            pressNotice("Today")
            let open=noticeButton("Today notifications")
            app.revealRow(open);open.tap()
        } else {
            let sidebar=app.collectionViews.containing(.button,identifier:"Account & devices").firstMatch
            let open=noticeButton("Notifications")
            XCTAssertTrue(sidebar.waitForExistence(timeout:5))
            for _ in 0..<4 {
                if open.exists && open.isHittable {break}
                sidebar.swipeUp(velocity:.slow)
            }
            pressNotice("Notifications")
        }
        XCTAssertTrue(app.navigationBars["Notifications"].firstMatch.waitForExistence(timeout:8))
    }
    private func showMorning() {
        XCTAssertTrue(morningRow.waitForExistence(timeout:15))
        app.revealRow(morningRow)
        if !noticeButton("Check this occurrence").exists {morningRow.tap()}
        app.pressNotificationRow("Check this occurrence")
        XCTAssertTrue(app.staticTexts[pier].firstMatch.waitForExistence(timeout:7))
        XCTAssertTrue(confirmedReminder.waitForExistence(timeout:18))
        XCTAssertTrue(confirmedReminder.label.contains("iPhone"))
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"delivery.confirmed.alarm").firstMatch.exists)
    }
    private func saveMorning(_ text:String) {
        let input=app.textFields["Alert label"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:7))
        pressNotice("Clear label")
        input.tap()
        input.typeText(text+"\n")
        XCTAssertEqual(input.value as? String,text)
        let review=noticeButton("Review schedule")
        app.revealRow(review)
        XCTAssertTrue(review.isEnabled)
        review.tap()
        pressNotice("Save schedule")
        XCTAssertTrue(input.waitForNonExistence(timeout:7))
    }
    private func waitForRequestSync() {
        let pending=noticeButton("delivery.pending")
        XCTAssertTrue(pending.waitForNonExistence(timeout:25))
        XCTAssertFalse(noticeButton("Resume delivery").exists)
    }
    private func returnFromDelivery() {
        let bar=app.navigationBars["This iPhone"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout:6))
        bar.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Notifications"].firstMatch.waitForExistence(timeout:6))
    }

    func testScheduleMorningOnPhone() {
        openHostedNotices()
        XCTAssertFalse(morningRow.exists)
        pressNotice("On this iPhone")
        if noticeButton("Allow reminders").waitForExistence(timeout:4) {
            pressNotice("Allow reminders");pressNotice("Continue")
        }
        // DeliveryTests has already exercised the real permission sheet.
        XCTAssertTrue(noticeButton("Turn off reminders here").waitForExistence(timeout:8))
        returnFromDelivery()
        pressNotice("New schedule")
        app.pressNotificationRow("Morning plan")
        saveMorning(pier)
        showMorning()
        pressNotice("All notifications")
        waitForRequestSync()
        app.terminate()
    }

    func testSeePhoneReportAndCancelOnTablet()throws {
        testOneHostedSignInEntry()
        try signIn()
        openHostedNotices()
        XCTAssertFalse(olderPhone.exists)
        showMorning()
        app.pressNotificationRow("Edit this date")
        XCTAssertTrue(app.descendants(matching:.any)["schedule.scope.day"].firstMatch.waitForExistence(timeout:5))
        saveMorning(pier+" later")
        XCTAssertTrue(app.staticTexts[pier+" later"].firstMatch.waitForExistence(timeout:7))
        XCTAssertTrue(confirmedReminder.waitForNonExistence(timeout:5))
        pressNotice("All notifications")
        XCTAssertTrue(olderPhone.waitForExistence(timeout:10))
        XCTAssertTrue(olderPhone.label.contains("iPhone"))
        waitForRequestSync()
        app.revealRow(morningRow)
        XCTAssertTrue(morningRow.label.contains("later"))
        if !noticeButton("Check this occurrence").exists {morningRow.tap()}
        app.pressNotificationRow("Cancel schedule")
        pressNotice("Cancel entire schedule")
        XCTAssertTrue(morningRow.waitForNonExistence(timeout:7))
        waitForRequestSync()
        XCTAssertTrue(olderPhone.exists)
        app.terminate()
    }

    func testPhoneClearsCancelledMorning() {
        openHostedNotices()
        XCTAssertTrue(morningRow.waitForNonExistence(timeout:22))
        pressNotice("On this iPhone")
        XCTAssertTrue(noticeButton("Turn off reminders here").waitForExistence(timeout:7))
        let count=app.staticTexts["Device request count"].firstMatch
        app.revealRow(count)
        XCTAssertTrue(count.wait(for:\.label,toEqual:"0 requests confirmed on this device.",timeout:12))
        returnFromDelivery()
        XCTAssertFalse(morningRow.exists)
        waitForRequestSync()
        app.terminate()
    }
    func testTabletSeesReconciledMorning() {
        openHostedNotices()
        XCTAssertTrue(olderPhone.waitForNonExistence(timeout:20))
        XCTAssertFalse(morningRow.exists)
        app.terminate();app.launchResumingNote()
        testLockAfterSpareSession()
    }
}
#endif
