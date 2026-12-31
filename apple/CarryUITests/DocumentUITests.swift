import XCTest

final class DocumentUITests:XCTestCase {
    private let app=XCUIApplication()
    private var back:XCUIElement { app.buttons["Back to note"] }
    private var insert:XCUIElement {app.buttons["Insert section"]}
    private var paragraphs:XCUIElementQuery {app.textViews.matching(NSPredicate(format:"identifier BEGINSWITH 'Paragraph '"))}
    private func open() {
        continueAfterFailure=false
        app.launch()
        if back.waitForExistence(timeout:2) {back.tap()}
        let plus=app.buttons["New note"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout:6))
        plus.tap()
        if back.waitForExistence(timeout:1.5) {back.tap()}
        let text=app.textViews["Note text"]
        XCTAssertTrue(text.waitForExistence(timeout:4))
        text.tap()
        text.typeText("River study")
        app.buttons["Edit document"].tap()
        XCTAssertTrue(insert.waitForExistence(timeout:5))
    }
    private func add(_ label:String) {
        insert.tap()
        let button=app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:4))
        button.tap()
    }
    private func cell(_ label:String) -> XCUIElement {
        app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",label)).firstMatch
    }
    func testEditSectionsAndReturnToTheSameTable() {
        open()
        add("Paragraph")
        let second=paragraphs.element(boundBy:1)
        XCTAssertTrue(second.waitForExistence(timeout:5))
        second.tap()
        second.typeText("Heron sightings")
        app.buttons["Format selection"].tap()
        app.buttons["Heading"].tap()
        add("Table")
        let count=cell("Row 1, column 1")
        XCTAssertTrue(count.waitForExistence(timeout:4))
        count.tap()
        count.typeText("Tide")
        let total=cell("Row 2, column 2")
        total.tap()
        total.typeText("47")
        XCTAssertEqual(total.value as? String,"47")
        app.buttons["Undo section edit"].tap()
        XCTAssertNotEqual(total.value as? String,"47")
        app.buttons["Redo section edit"].tap()
        XCTAssertEqual(total.value as? String,"47")
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(insert.waitForExistence(timeout:6))
        XCTAssertTrue(total.waitForExistence(timeout:5))
        XCTAssertEqual(count.value as? String,"Tide")
        XCTAssertEqual(total.value as? String,"47")
        XCTAssertEqual(second.value as? String,"Heron sightings")
        back.tap()
        XCTAssertTrue(app.textViews["Note text"].waitForExistence(timeout:5))
        XCTAssertEqual(app.textViews["Note text"].value as? String,"River study")
        app.buttons["View full document"].tap()
        XCTAssertTrue(total.waitForExistence(timeout:5))
        XCTAssertEqual(total.value as? String,"47")
        back.tap()
    }

    func testPaperLabelBelongsToBothEditableCopiesAfterRelaunch() {
        open()
        back.tap()
        app.buttons["Write"].tap()
        let options=app.buttons["Paper and options"]
        XCTAssertTrue(options.waitForExistence(timeout:5))
        options.tap()
        app.buttons["Add text to paper"].tap()
        let field=app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.tap()
        field.typeText("North bank")
        app.alerts.buttons["Add text"].tap()
        app.buttons["Notebook pages"].tap()
        app.buttons["Options for page 1"].tap()
        app.buttons["Duplicate page"].tap()
        XCTAssertTrue(app.buttons["Options for page 2"].waitForExistence(timeout:5))
        app.buttons["Done"].tap()
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(options.waitForExistence(timeout:6))
        options.tap()
        app.buttons["View typed text"].tap()
        XCTAssertTrue(app.staticTexts["North bank"].firstMatch.waitForExistence(timeout:4))
        let labels=app.staticTexts.matching(NSPredicate(format:"label == 'North bank'"))
        XCTAssertEqual(labels.count,2)
        app.buttons["Done"].tap()
        app.buttons["Notebook pages"].tap()
        app.buttons["Options for page 1"].tap()
        app.buttons["Remove page"].tap()
        app.buttons["Remove page"].tap()
        XCTAssertTrue(app.buttons["Restore page"].waitForExistence(timeout:5))
        app.terminate()
        app.launchResumingNote()
        XCTAssertTrue(options.waitForExistence(timeout:8))
        options.tap()
        app.buttons["View typed text"].tap()
        XCTAssertTrue(labels.firstMatch.waitForExistence(timeout:5))
        XCTAssertEqual(labels.count,1)
        app.buttons["Done"].tap()
        app.buttons["Notebook pages"].tap()
        app.buttons["Restore page"].tap()
        app.buttons["Done"].tap()
        options.tap()
        app.buttons["View typed text"].tap()
        XCTAssertTrue(labels.firstMatch.waitForExistence(timeout:5))
        XCTAssertEqual(labels.count,2)
        app.buttons["Done"].tap()
        back.tap()
        XCTAssertTrue(app.buttons["View full document"].waitForExistence(timeout:5))
    }
}
