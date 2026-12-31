#if targetEnvironment(simulator) && CARRY_RECOVERY
import XCTest

// These scenarios require a new, isolated loopback account and a cold restart
// between languages. The production app has no path for seeding test settings.
extension HandoffTests {
    private func changeLanguage(_ name:String,speech:String,replies:String,example:String,expected:String) {
        let button=app.buttons["Account & devices"].firstMatch
        XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:9))
        button.tap()
        for key in ["account.data","region.open","region.language"] {
            let link=app.buttons[key].firstMatch
            XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:8))
            link.tap()
        }
        let language=app.buttons[name].firstMatch
        XCTAssertTrue(language.wait(for:\.isHittable,toEqual:true,timeout:6))
        language.tap()
        let transcription=app.buttons["region.speech"].firstMatch
        XCTAssertTrue(transcription.wait(for:\.isHittable,toEqual:true,timeout:6))
        transcription.tap()
        let selected=app.buttons[speech].firstMatch
        XCTAssertTrue(selected.wait(for:\.isHittable,toEqual:true,timeout:6))
        selected.tap()
        let picker=app.buttons["region.replies"].firstMatch
        XCTAssertTrue(picker.wait(for:\.isHittable,toEqual:true,timeout:6))
        picker.tap()
        let reply=app.buttons[replies].firstMatch
        XCTAssertTrue(reply.wait(for:\.isHittable,toEqual:true,timeout:6))
        reply.tap()
        let sample=app.staticTexts["region.replySample"].firstMatch
        for _ in 0..<4 where !sample.exists || !sample.isHittable {app.swipeUp()}
        XCTAssertTrue(sample.waitForExistence(timeout:6))
        XCTAssertEqual(sample.label,example)
        let save=app.buttons["region.save"].firstMatch
        for _ in 0..<5 where !save.exists || !save.isHittable {app.swipeUp()}
        XCTAssertTrue(save.wait(for:\.isHittable,toEqual:true,timeout:7))
        save.tap()
        XCTAssertTrue(app.navigationBars[expected].waitForExistence(timeout:12))
        app.terminate()
        app.launchResumingNote()
    }

    func testFrenchAcrossPhoneDraftRelaunch() throws {
        let local=" Draft only."
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:2){back.tap()}
        if app.buttons["Sign in"].firstMatch.waitForExistence(timeout:2) {
            try testCreateOnPhone()
        }
        XCTAssertTrue(editor.waitForExistence(timeout:9))
        if editor.value as? String==first {
            editor.coordinate(withNormalizedOffset:CGVector(dx:0.9,dy:0.7)).tap()
            editor.typeText(local)
            if app.buttons["Done"].firstMatch.exists {app.buttons["Done"].firstMatch.tap()}
        }
        waitForText(first+local)
        changeLanguage("Français",speech:"Spanish",replies:"العربية",example:"أيّ أصل تقصد؟ ما زالت هذه النتائج منفصلة.",expected:"Compte et données")
        waitForText(first+local)
        XCTAssertTrue(app.buttons["Enregistrer dans l’espace de travail"].firstMatch.waitForExistence(timeout:8))
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testTabletReadsOnlySavedTextAndChoosesArabic() throws {
        try signIn()
        waitForText(first)
        XCTAssertTrue(app.buttons["Écrire à la main"].firstMatch.exists)
        changeLanguage("العربية",speech:"Réglage du système",replies:"Français",example:"Quel original vouliez-vous consulter ? Ces résultats restent distincts.",expected:"الحساب والبيانات")
        waitForText(first)
        XCTAssertTrue(app.buttons["كتابة بخط اليد"].firstMatch.waitForExistence(timeout:8))
    }

    func testPhoneReceivesLanguageWithLocalSelection() {
        waitForText(first+" Draft only.")
        XCTAssertTrue(app.buttons["حفظ في مساحة العمل"].firstMatch.waitForExistence(timeout:22))
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }
}
#endif
