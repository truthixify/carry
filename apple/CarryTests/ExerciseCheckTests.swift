import XCTest
@testable import Carry

extension SpareTests {
    func testLocalExerciseUsesOnlyItsAuthorsRuleAndNeverQueuesAnAnswer()throws {
        for rule in [nil,ExerciseRule.exact,.ignoreCase] {
            var book=Notebook(account:account())
            var item=work(.exercise,45)
            item.rule=rule
            book.spare.items=[item]
            let request=ShortRequest(minutes:5,input:.type,selected:[space],offline:true)
            try book.planShortWork(request,at:at)
            XCTAssertFalse(book.spare.runs[0].turns[0].revealAnswer(at:at))
            book.spare.runs[0].turns[0].response=" west BANK \n"
            XCTAssertTrue(book.spare.runs[0].turns[0].revealAnswer(at:at))
            XCTAssertFalse(book.spare.runs[0].turns[0].revealAnswer(at:at.addingTimeInterval(1)))
            let turn=try XCTUnwrap(book.spare.active?.turns.first)
            if let rule {
                let check=try XCTUnwrap(turn.checkedAnswer)
                XCTAssertEqual(check.rule,rule)
                XCTAssertEqual(check.checked,at)
                XCTAssertEqual(check.matched,rule == .ignoreCase)
                book.spare.runs[0].complete(check.matched ? .missed:.recalled)
                XCTAssertNotNil(book.spare.active)
                XCTAssertThrowsError(try book.submitShortWork(item.id))
                book.spare.runs[0].complete(check.result,at:at.addingTimeInterval(45))
            } else {
                XCTAssertNil(turn.checkedAnswer)
                book.spare.runs[0].complete(.recalled,at:at.addingTimeInterval(45))
            }
            let copy=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
            let saved=try XCTUnwrap(copy.spare.runs.first?.turns.first)
            XCTAssertEqual(saved.response," west BANK \n")
            XCTAssertEqual(saved.checkedAnswer,turn.checkedAnswer)
            XCTAssertEqual(saved.result,rule == .exact ? .missed:.recalled)
            XCTAssertTrue(copy.spare.pending.isEmpty && copy.clips.isEmpty && copy.spare.active==nil)
        }
    }
    func testAnswerCheckKeepsNumbersAccentsPunctuationAndBlankInputDistinct() {
        XCTAssertFalse(ExerciseRule.ignoreCase.matches("resume","résumé"))
        XCTAssertFalse(ExerciseRule.ignoreCase.matches("125","12.5"))
        XCTAssertFalse(ExerciseRule.exact.matches(" \n"," "))
        XCTAssertTrue(ExerciseRule.exact.matches(" ١٢٫٥ ","١٢٫٥"))
        XCTAssertTrue(ExerciseRule.ignoreCase.matches("ÉCOLE","école"))
        XCTAssertFalse(ExerciseRule.exact.matches("West","west"))
    }
}
