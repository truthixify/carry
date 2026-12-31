#if targetEnvironment(simulator)
import XCTest

// Run with one disposable account, beginning with testCreateOnPhone.
extension HandoffTests {
    private var question:String {"Where was the marker?"}
    private var otherQuestion:String {"Who counted it?"}
    private var words:String {"Beside the gate."}

    private func shortButton(_ name:String)->XCUIElement {app.buttons[name].firstMatch}
    private func shortField(_ id:String)->XCUIElement {
        app.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    private func shortTap(_ button:XCUIElement,up:Bool=true,file:StaticString=#filePath,line:UInt=#line) {
        app.revealRow(button,up:up,file:file,line:line)
        XCTAssertTrue(button.wait(for:\.isEnabled,toEqual:true,timeout:7),file:file,line:line)
        button.tap()
    }
    private func writeAnswer(_ text:String,in id:String) {
        let input=shortField(id)
        app.revealRow(input)
        input.tap();input.typeText(text)
        XCTAssertEqual(input.value as? String,text)
        let done=shortButton("Done")
        if done.waitForExistence(timeout:1) && done.isHittable {done.tap()}
    }
    private func openShortSession() {
        waitForText(first)
        waitForRevision(1,by:"iPhone")
        XCTAssertFalse(app.webViews.firstMatch.exists)
        navigationMenu("Spare Five")
        XCTAssertTrue(app.navigationBars["Spare Five"].firstMatch.waitForExistence(timeout:7))
    }
    private func readCurrentPrompt(_ prompt:String,file:StaticString=#filePath,line:UInt=#line) {
        // Changing tasks recreates the form. Its old rows can still have
        // frames during the transition and cannot be hit-tested reliably.
        let heading=app.navigationBars["Spare Five"].firstMatch
        let target=app.staticTexts[prompt].firstMatch
        for step in 0...5 {
            if target.waitForExistence(timeout:1) {
                let rect=target.frame
                if !rect.isEmpty,rect.minY>=heading.frame.maxY,app.frame.contains(rect) {
                    XCTAssertEqual(target.label,prompt,file:file,line:line)
                    XCTAssertTrue(target.isHittable,file:file,line:line)
                    return
                }
            }
            if step<5 {app.swipeDown(velocity:.slow)}
        }
        XCTFail("The active question did not become visible",file:file,line:line)
    }
    private func addPreparedQuestion(_ prompt:String) {
        shortTap(shortButton("Prepare a short task"))
        let form=app.navigationBars["Prepare a task"].firstMatch
        XCTAssertTrue(form.waitForExistence(timeout:6))
        app.revealRow(app.staticTexts[first].firstMatch)
        writeAnswer(prompt,in:"spare.question")
        shortTap(shortButton("Keep on this device"))
        XCTAssertTrue(form.waitForNonExistence(timeout:6))
    }

    func testPrepareShortListOnPhone() {
        openShortSession()
        let clock=shortButton("spare.time")
        if clock.waitForExistence(timeout:2) {
            // A previous interruption can leave an unanswered session running.
            // Keep it in history, then start again with those same two tasks.
            app.revealRow(app.staticTexts["1 of 2"].firstMatch)
            app.revealRow(app.staticTexts[question].firstMatch)
            let field=shortField("spare.answer")
            app.revealRow(field)
            guard let value=field.value as? String,["","Your own words"].contains(value) else {
                return XCTFail("Expected a fresh prompt")
            }
            shortTap(shortButton("Finish early"))
            shortTap(shortButton("Keep attempts and finish"))
            shortTap(shortButton("Choose another session"),up:false)
        } else {
            addPreparedQuestion(question)
            addPreparedQuestion(otherQuestion)
        }
        let start=shortButton("spare.start")
        app.revealRow(start)
        XCTAssertTrue(start.label.contains("2 items"))
        start.tap()
        XCTAssertTrue(app.staticTexts[question].firstMatch.waitForExistence(timeout:6))
        func input(_ mode:String)->XCUIElement {shortButton("Input, "+mode)}
        shortTap(input("Speak or type"),up:false)
        shortTap(shortButton("Speak only"))
        app.revealRow(shortButton("Record answer"))
        shortTap(input("Speak only"),up:false)
        shortTap(shortButton("Quiet · type"))
        XCTAssertTrue(input("Quiet · type").waitForExistence(timeout:5))
        XCTAssertFalse(shortButton("Record answer").exists)
        shortTap(clock,up:false)
        shortTap(shortButton("5 minutes"))
        // The countdown updates once per second after the menu closes.
        let shortened=XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
            let remaining=Int((clock.value as? String ?? "").prefix(while:{$0.isNumber})) ?? 0
            return (240...300).contains(remaining)
        },object:clock)
        XCTAssertEqual(XCTWaiter.wait(for:[shortened],timeout:5),.completed)
        writeAnswer(words,in:"spare.answer")
        shortTap(shortButton("Use my words after this paragraph"))
        let rewrite=shortField("spare.rewrite")
        app.revealRow(rewrite)
        XCTAssertEqual(rewrite.value as? String,first+" "+words)
        shortTap(shortButton("Another task"))
        let option=app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",otherQuestion)).firstMatch
        shortTap(option)
        readCurrentPrompt(otherQuestion)
        shortTap(shortButton("Skip this one"))
        readCurrentPrompt(question)
        XCTAssertEqual(shortField("spare.answer").value as? String,words)
        shortTap(shortButton("Save draft and skip"))
        app.revealRow(app.staticTexts["That’s the end of this list."].firstMatch,up:false)
        app.terminate()
    }

    private func answerRow(_ status:String)->XCUIElement {
        app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS %@",question,status)).firstMatch
    }
    func testSendResumedAnswerOnPhone() {
        openShortSession()
        shortTap(answerRow("Skipped"))
        shortTap(shortButton("Resume this answer"))
        app.revealRow(app.staticTexts["1 of 1"].firstMatch,up:false)
        let answer=shortField("spare.answer")
        app.revealRow(answer)
        XCTAssertEqual(answer.value as? String,words)
        let rewrite=shortField("spare.rewrite")
        app.revealRow(rewrite)
        XCTAssertEqual(rewrite.value as? String,first+" "+words)
        shortTap(shortButton("Send to Review"))
        shortTap(shortButton("Send answer to Review"))
        XCTAssertTrue(answerRow("Needs review").waitForExistence(timeout:20))
        XCTAssertFalse(shortButton("Resume this answer").exists)
        app.terminate()
    }

    func testReadAndDeclineAnswerOnTablet()throws {
        #if !CARRY_RECOVERY
        testOneHostedSignInEntry()
        #endif
        try signIn()
        waitForText(first)
        waitForRevision(1,by:"iPhone")
        // The iPad sidebar scrolls independently of the editor.
        let sidebar=app.collectionViews.containing(.button,identifier:"Account & devices").firstMatch
        let review=shortButton("Review & alerts")
        XCTAssertTrue(sidebar.waitForExistence(timeout:5))
        for _ in 0..<4 {
            if review.exists && review.isHittable {break}
            sidebar.swipeUp(velocity:.slow)
        }
        XCTAssertTrue(review.wait(for:\.isHittable,toEqual:true,timeout:5))
        review.tap()
        let decision=shortButton("Decision Explanation · Riverside notes")
        shortTap(decision)
        app.revealRow(app.staticTexts[question].firstMatch)
        app.revealRow(app.staticTexts[words].firstMatch)
        app.revealRow(app.staticTexts[first+" "+words].firstMatch)
        shortTap(shortButton("Reject"))
        XCTAssertTrue(shortButton("Reject").waitForNonExistence(timeout:15))
        app.terminate();app.launchResumingNote()
        testLockAfterSpareSession()
    }

    func testReadDeclinedAnswerOnPhone() {
        openShortSession()
        let row=answerRow("Declined")
        XCTAssertTrue(row.waitForExistence(timeout:15))
        shortTap(row)
        app.revealRow(app.staticTexts[words].firstMatch)
        XCTAssertFalse(shortButton("Resume this answer").exists)
        app.terminate();app.launchResumingNote()
        testLockAfterSpareSession()
    }

    func testLockAfterSpareSession() {
        waitForText(first)
        waitForRevision(1,by:"iPhone")
        signOutAndLock()
    }
}
#endif
