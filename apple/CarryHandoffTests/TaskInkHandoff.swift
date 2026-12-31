#if targetEnvironment(simulator)
import XCTest

extension HandoffTests {
    func testSaveTwoSheetsForHandwrittenTask() throws {
        #if !CARRY_RECOVERY
        testOneHostedSignInEntry()
        #endif
        try signIn()
        waitForText(first)
        app.buttons["Write"].firstMatch.tap()
        expectStrokes(0)
        let finger=app.buttons["Draw with finger"].firstMatch
        if finger.value as? String != "On" {finger.tap()}
        mark(0.23)
        expectStrokes(1)
        app.buttons["Add page"].firstMatch.tap()
        expectStrokes(0)
        mark(0.40)
        expectStrokes(1)
        app.buttons["Highlighter"].firstMatch.tap()
        mark(0.42)
        expectStrokes(2)
        save()
    }

    func testLinkTheMiddleOfTheSecondSheet() throws {
        expectStrokes(2)
        XCTAssertEqual(app.buttons["Notebook pages"].firstMatch.value as? String,"Page 2 of 2")
        app.buttons["Paper and options"].firstMatch.tap()
        let link=app.buttons["Add task from page"].firstMatch
        XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:8))
        link.tap()
        let title=app.descendants(matching:.any).matching(identifier:"task.title").firstMatch
        XCTAssertTrue(title.wait(for:\.isHittable,toEqual:true,timeout:8))
        title.tap()
        title.typeText("Check middle calculation")
        let done=app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout:2),done.isHittable {done.tap()}
        let region=app.buttons["Middle third"].firstMatch
        XCTAssertTrue(region.wait(for:\.isHittable,toEqual:true,timeout:5))
        region.tap()
        XCTAssertTrue(region.wait(for:\.isSelected,toEqual:true,timeout:5))
        sharingButton("Save task")
        XCTAssertTrue(title.waitForNonExistence(timeout:10))
        expectStrokes(2)
    }

    func testPhoneOpensHandwritingFromTask() {
        waitForText(first)
        let refresh=app.buttons["Refresh"].firstMatch
        XCTAssertTrue(refresh.wait(for:\.isHittable,toEqual:true,timeout:8))
        refresh.tap()
        navigationMenu("Projects")
        let project=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'project.open.'")).firstMatch
        XCTAssertTrue(project.wait(for:\.isHittable,toEqual:true,timeout:8))
        project.tap()
        let tasks=app.segmentedControls.buttons["Tasks"].firstMatch
        sharingElement(tasks).tap()
        let link=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'task.ink.'")).firstMatch
        sharingElement(link).tap()
        expectStrokes(2)
        XCTAssertEqual(app.buttons["Notebook pages"].firstMatch.value as? String,"Page 2 of 2")
        let highlight=app.buttons["Dismiss handwriting highlight"].firstMatch
        XCTAssertTrue(highlight.wait(for:\.isHittable,toEqual:true,timeout:5))
        highlight.tap()
        XCTAssertTrue(highlight.waitForNonExistence(timeout:4))
        app.terminate()
        app.launchResumingNote()
        expectStrokes(2)
        XCTAssertFalse(highlight.exists)
        XCTAssertFalse(app.buttons["Save to workspace"].firstMatch.exists)
    }

    func testFinishHandwritingTaskSession() {
        let back=app.buttons["Back to note"].firstMatch
        if back.waitForExistence(timeout:3) {back.tap()}
        waitForText(first)
        XCTAssertEqual(title.value as? String,"Riverside notes")
        signOutAndLock()
    }
}
#endif
