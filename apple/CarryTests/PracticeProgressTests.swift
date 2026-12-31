import XCTest
@testable import Carry

extension PracticeTests {
    func testSessionShortensForAnExamAndRecalculatesWithoutMovingTheExam()throws {
        var b=notebook()
        b.account?.library?.practice=[question(),question(),question()]
        let before=b.practiceSet(space:space,minutes:15,count:3,early:false,now:now)
        XCTAssertEqual(before.selected.count,3)
        let exam=try b.schedule(.set(AgendaValue(kind:.exam,title:"Practical",
            start:time("2027-04-05",489),minutes:45,fixed:true),space:space))
        let fixed=b.events
        XCTAssertEqual(before.stop(in:b),now.addingTimeInterval(9*60))
        XCTAssertNil(before.current(b,now:now.addingTimeInterval(9*60)))
        let limited=b.practiceSet(space:space,minutes:15,count:3,early:false,now:now)
        XCTAssertEqual(limited.selected.count,2)
        XCTAssertEqual(b.events,fixed)
        let moved=try b.schedule(.set(AgendaValue(kind:.exam,title:"Practical",
            start:time("2027-04-05",484),minutes:45,fixed:true),id:exam.id,space:space,version:exam.version))
        XCTAssertEqual(before.stop(in:b),now.addingTimeInterval(4*60))
        XCTAssertEqual(b.practiceSet(space:space,minutes:15,count:3,early:false,now:now).selected.count,1)
        XCTAssertTrue(b.practiceSet(space:space,minutes:15,count:3,early:false,now:now.addingTimeInterval(5*60)).selected.isEmpty)
        XCTAssertEqual(b.events.first?.version,moved.version)
    }
    func testEarlierPracticeDraftIsNotSubmittedAgainstAnEditedQuestion()throws {
        var b=notebook()
        let old=question(),other=question()
        b.account?.library?.practice=[old,other]
        b.school.session=b.practiceSet(space:space,minutes:15,count:2,early:false,now:now)
        let draft=PracticeDraft(old,owner:owner,loop:LoopPlan(limit:0))
        try b.savePracticeDraft(draft,at:now)
        let restored=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(b))
        XCTAssertEqual(restored.practiceDraft(old),draft)
        XCTAssertTrue(restored.school.pending.isEmpty)
        XCTAssertThrowsError(try b.savePracticeDraft(PracticeDraft(old,owner:newID()),at:now))
        XCTAssertThrowsError(try b.answerCard(old,choice:PracticeDraft(old,owner:owner).fields,seconds:30,now:now))
        let revised=question(version:2,id:old.id)
        b.account?.library?.practice=[revised,other]
        XCTAssertEqual(b.practiceDraft(revised),draft)
        XCTAssertThrowsError(try b.answerCard(revised,choice:draft.fields,seconds:12,now:now))
        let current=PracticeDraft(revised,owner:owner,loop:draft.loop)
        XCTAssertThrowsError(try b.savePracticeDraft(current,at:now))
        try b.savePracticeDraft(current,replace:draft,at:now)
        XCTAssertEqual(b.practiceDraft(revised),current)
        XCTAssertThrowsError(try b.clearPracticeDraft(draft))
        let active=try XCTUnwrap(b.school.session)
        XCTAssertEqual(active.current(b,now:now),other)
        XCTAssertEqual(active.report(in:b,at:now).first{$0.id==old.id}?.status,.changed)
        try b.clearPracticeDraft(current)
        XCTAssertNil(b.practiceDraft(revised))
        XCTAssertTrue(b.school.pending.isEmpty)
    }

    func testSessionDistinguishesPassLocalCheckAndUnsentWorkWithoutGivingCredit()throws {
        var b=notebook()
        let a=question(),z=question(),later=question()
        b.account?.library?.practice=[a,z,later]
        b.school.session=b.practiceSet(space:space,minutes:15,count:3,early:false,now:now)
        b.school.session?.skipped.append(z.id)
        let draft=PracticeDraft(a,owner:owner)
        try b.savePracticeDraft(draft,at:now)
        try b.answerCard(a,choice:draft.fields,seconds:20,now:now)
        let report=try XCTUnwrap(b.school.session).report(in:b,at:now)
        XCTAssertEqual(report.first{$0.id==a.id}?.status,.saved)
        XCTAssertEqual(report.first{$0.id==z.id}?.status,.passed)
        XCTAssertFalse(report.contains{$0.status.accepted})
        XCTAssertNil(b.practiceDraft(a))
        XCTAssertEqual(b.school.session?.current(b,now:now)?.id,later.id)
        b.school.pending[0].problem="Review the updated question."
        let rejected=b.school.pending[0]
        try b.setLessonAside(rejected)
        let reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(b))
        let run=try XCTUnwrap(reopened.school.session)
        XCTAssertEqual(run.report(in:reopened,at:now).first{$0.id==a.id}?.status,.attention)
        XCTAssertEqual(run.current(reopened,now:now)?.id,later.id)
        XCTAssertTrue(reopened.card(a.id)!.attempts.isEmpty)
    }
}
