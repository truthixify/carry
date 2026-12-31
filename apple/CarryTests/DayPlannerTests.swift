import XCTest
@testable import Carry

final class DayPlannerTests:XCTestCase {
    let day="2027-02-03"
    let zone=TimeZone(identifier:"Europe/Berlin")!
    let space=AgendaStore.local
    func time(_ minute:Int)->AgendaStamp {AgendaStamp(day:day,zone:zone.identifier,minute:minute)}
    var now:Date {time(300).instant()!}
    func entry(_ kind:AgendaKind,_ minute:Int,_ duration:Int,_ title:String="Review")->AgendaValue {
        AgendaValue(kind:kind,title:title,start:time(minute),minutes:duration,estimate:duration,fixed:kind.usuallyFixed,private:kind == .busy)
    }
    func plan(_ book:Notebook)->DayPlan {DayPlan(book,day:day,zone:zone,now:now)}

    func testReviewEarlierStartRetainsTheUpdatedDeadlineAndReminderAfterRestart() throws {
        var book=Notebook()
        var task=entry(.task,600,45,"Water study")
        task.reminders=[10]
        task.due=time(900)
        let saved=try book.schedule(.set(task,space:space))
        let exam=try book.schedule(.set(entry(.exam,600,50,"Ecology"),space:space))
        let original=try XCTUnwrap(saved.occurrence(0,in:zone))
        let choices=try XCTUnwrap(AgendaOpenings(original,in:book,zone:zone,now:now))
        let chosen=try XCTUnwrap(choices.choices.first)
        try choices.apply(chosen,to:&book,now:now)
        let moved=try XCTUnwrap(book.events.first{$0.id==saved.id})
        let first=try XCTUnwrap(moved.occurrence(0,in:zone))
        XCTAssertNil(AgendaTimeReturn(first,in:book,zone:zone))
        var change=AgendaDraft(moved,first,scope:.once)
        change.value.title="Updated title"
        change.value.minutes=35
        change.value.due=time(890)
        change.value.reminders=[15,60]
        let later=try book.schedule(change.command)
        let data=try JSONEncoder().encode(book)
        var restarted=try JSONDecoder().decode(Notebook.self,from:data)
        let item=try XCTUnwrap(later.occurrence(0,in:zone))
        let preview=try XCTUnwrap(AgendaTimeReturn(item,in:restarted,zone:zone))
        XCTAssertTrue(preview.overlap)
        XCTAssertTrue(preview.changedLeads)
        XCTAssertTrue(preview.permitted)
        let expected=[time(830).instant()!,time(875).instant()!]
        XCTAssertEqual(preview.reminders,expected)
        XCTAssertThrowsError(try preview.apply(to:&restarted,now:now))
        XCTAssertEqual(restarted.events,book.events)
        var anotherChange=restarted
        _=try anotherChange.schedule(.set(entry(.busy,670,20,"Busy"),space:space))
        XCTAssertThrowsError(try preview.apply(to:&anotherChange,acceptOverlap:true,now:now))
        try preview.apply(to:&restarted,acceptOverlap:true,now:now)
        let restored=try XCTUnwrap(restarted.events.first{$0.id==saved.id}?.occurrence(0,in:zone))
        var expectedValue=change.value
        expectedValue.start=task.start
        XCTAssertEqual(restored.value,expectedValue)
        XCTAssertNil(AgendaTimeReturn(restored,in:restarted,zone:zone))
        XCTAssertEqual(restarted.events.first{$0.id==exam.id},exam)
        let times=AlertPlan(restarted,now:now,local:zone).events.filter{$0.ref.id==saved.id}.map(\.time)
        XCTAssertEqual(times,expected)
        XCTAssertEqual(restarted.agenda.planHistory?.last?.restoredFrom,preview.decision.id)
        XCTAssertThrowsError(try preview.apply(to:&restarted,acceptOverlap:true,now:now))
    }

    func testReturnRefusesAChangedStartAndDoesNotOverrideNewAvailabilityOrAPin() throws {
        var book=Notebook()
        let task=try book.schedule(.set(entry(.session,660,30),space:space))
        _=try book.schedule(.set(entry(.class,660,35),space:space))
        let options=try XCTUnwrap(AgendaOpenings(try XCTUnwrap(task.occurrence(0,in:zone)),in:book,zone:zone,now:now))
        try options.apply(try XCTUnwrap(options.choices.first{$0.start>options.item.when}),to:&book,now:now)
        let moved=try XCTUnwrap(book.events.first{$0.id==task.id})
        var edit=AgendaDraft(moved,try XCTUnwrap(moved.occurrence(0,in:zone)),scope:.once)
        edit.value.available=time(680)
        let constrained=try book.schedule(edit.command)
        let current=try XCTUnwrap(constrained.occurrence(0,in:zone))
        let preview=try XCTUnwrap(AgendaTimeReturn(current,in:book,zone:zone))
        XCTAssertTrue(preview.outsideAvailability)
        XCTAssertFalse(preview.permitted)
        XCTAssertThrowsError(try preview.apply(to:&book,acceptOverlap:true,now:now))
        edit=AgendaDraft(constrained,current,scope:.once)
        edit.value.start=time(800)
        let later=try book.schedule(edit.command)
        XCTAssertNil(AgendaTimeReturn(try XCTUnwrap(later.occurrence(0,in:zone)),in:book,zone:zone))
        edit=AgendaDraft(later,try XCTUnwrap(later.occurrence(0,in:zone)),scope:.once)
        edit.value.start=current.value.start
        edit.value.fixed=true
        let pinned=try book.schedule(edit.command)
        XCTAssertNil(AgendaTimeReturn(try XCTUnwrap(pinned.occurrence(0,in:zone)),in:book,zone:zone))
    }

    func testUnsplittableWorkReportsDeficitAndPreservesDeadline() throws {
        var book=Notebook()
        book.agenda.preferences=DayPreferences(begin:600,finish:630,between:0)
        var task=entry(.task,600,50)
        task.due=time(630)
        task.reminders=[10]
        let original=try book.schedule(.set(task,space:space))
        let planning=plan(book)
        XCTAssertEqual(planning.shortage,20)
        XCTAssertEqual(planning.free,30)
        XCTAssertEqual(planning.spare,0)
        let option=try XCTUnwrap(planning.offers.first)
        XCTAssertEqual(option.answer,.shortened)
        XCTAssertEqual(option.missing,20)
        XCTAssertEqual(book.events.first,original)
        try book.recordChoice(option,day:day,zone:zone,choice:option.answer)
        let result=try XCTUnwrap(book.events.first)
        XCTAssertEqual(result.segments[0].value.minutes,30)
        XCTAssertEqual(result.segments[0].value.estimate,50)
        XCTAssertEqual(result.segments[0].value.due,time(630))
        XCTAssertEqual(result.segments[0].value.reminders,[10])
        XCTAssertEqual(result.occurrence(0,in:zone)?.state,.open)
        let undo=AgendaCommand(kind:.undo,id:result.id,space:space,version:result.version,change:result.last)
        try book.schedule(undo)
        XCTAssertEqual(book.events.first?.segments.first?.value,task)
    }

    func testDelayedClassKeepsPinnedTimeAndInvalidatesAStaleChoice() throws {
        var book=Notebook()
        book.agenda.preferences=DayPreferences(begin:540,finish:750,between:0)
        var lecture=entry(.class,540,45,"Lab")
        let saved=try book.schedule(.set(lecture,space:space))
        let exam=try book.schedule(.set(entry(.exam,685,65,"Exam"),space:space))
        let pause=try book.schedule(.set(entry(.rest,660,25,"Lunch"),space:space))
        let task=try book.schedule(.set(entry(.session,585,55),space:space))
        let old=try XCTUnwrap(plan(book).offers.first)
        XCTAssertEqual(old.missing,0)
        lecture.minutes+=40
        _=try book.schedule(.set(lecture,id:saved.id,space:space,version:1))
        XCTAssertThrowsError(try book.recordChoice(old,day:day,zone:zone,choice:.kept))
        let revised=plan(book)
        XCTAssertEqual(revised.free,35)
        XCTAssertEqual(revised.shortage,20)
        XCTAssertEqual(revised.offers.map(\.item.entry),[task.id])
        let suggestion=try XCTUnwrap(revised.offers.first)
        XCTAssertEqual(suggestion.slots.first?.start,time(625).instant())
        XCTAssertEqual(suggestion.slots.first?.end,time(660).instant())
        try book.recordChoice(suggestion,day:day,zone:zone,choice:.declined)
        XCTAssertTrue(plan(book).offers.isEmpty)
        XCTAssertTrue(book.events.contains(pause))
        XCTAssertTrue(book.events.contains(exam))
        XCTAssertTrue(book.events.contains(task))
    }

    func testPrivateBusyTimeLearningConsentAndSplitAreIndependent() throws {
        var book=Notebook()
        book.agenda.preferences=DayPreferences(begin:540,finish:630,between:0)
        var work=entry(.task,550,50)
        work.split=true
        let entryID=try book.schedule(.set(work,space:space)).id
        let privateSlot=try book.schedule(.set(entry(.busy,570,30,"Private appointment"),space:space))
        book.agenda.observations=[StudyDuration(space:space,entry:entryID,at:now,minutes:20)]
        let first=plan(book)
        XCTAssertFalse(first.next?.contains("Private appointment") ?? true)
        XCTAssertFalse(first.review.contains{$0.entry==privateSlot.id})
        let proposal=try XCTUnwrap(first.offers.first)
        XCTAssertNil(proposal.observed)
        XCTAssertEqual(proposal.answer,.split)
        XCTAssertEqual(proposal.slots.map(\.minutes),[30,20])
        XCTAssertEqual(try proposal.changes(in:book,zone:zone).count,2)
        book.agenda.preferences?.learn=true
        XCTAssertEqual(plan(book).offers.first?.observed?.minutes,20)
        book.agenda.preferences?.excluded.insert(space)
        XCTAssertTrue(plan(book).offers.isEmpty)
        XCTAssertTrue(plan(book).review.isEmpty)
    }
}
