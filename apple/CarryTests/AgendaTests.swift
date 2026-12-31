import XCTest
@testable import Carry

final class AgendaTests:XCTestCase {
    let newYork=TimeZone(identifier:"America/New_York")!
    let tokyo=TimeZone(identifier:"Asia/Tokyo")!
    let local=AgendaStore.local
    let start=AgendaStamp(day:"2027-01-04",zone:"America/New_York",minute:9*60)

    func account(_ owner:String,_ device:String,_ space:String,entries:[AgendaSeries]=[])->Account {
        Account(version:1,owner:owner,name:"Estuary",device:device,identity:"development",cursor:"cursor",
            devices:[],spaces:[Space(id:space,title:"River")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
            library:ProjectLibrary(calendar:entries,closed:[],activity:[]))
    }

    func testResolveOneOverlapWithoutMovingTheRestOfTheClassOrItsDeadline() throws {
        let owner=newID(),device=newID(),space=newID()
        var book=Notebook(account:account(owner,device,space))
        let now=try XCTUnwrap(start.instant()).addingTimeInterval(-3600)
        var due=start
        due.minute=12*60
        let lesson=AgendaValue(kind:.session,title:"Sample lab",start:start,minutes:45,estimate:120,
                               due:due,reminders:[15],rule:AgendaRule(frequency:.daily,count:5))
        var series=try book.schedule(.set(lesson,space:space))
        series=try book.schedule(.mark(.done,try XCTUnwrap(series.occurrence(0,in:newYork))))
        let second=try XCTUnwrap(series.occurrence(1,in:newYork))
        let fixed=AgendaValue(kind:.exam,title:"Midterm",start:second.value.start,minutes:60,fixed:true)
        let pinned=try book.schedule(.set(fixed,space:space))
        let hidden=AgendaValue(kind:.busy,title:"Sensitive appointment",start:second.value.start,minutes:75,fixed:true,private:true)
        let busy=try book.schedule(.set(hidden,space:space))
        let before=book.calendarBasis,queue=book.agenda.queue
        let proposal=try XCTUnwrap(AgendaOpenings(second,in:book,zone:newYork,now:now))
        XCTAssertEqual(proposal.conflicts.map(\.entry),[pinned.id])
        XCTAssertTrue(proposal.busy)
        XCTAssertNil(AgendaOpenings(try XCTUnwrap(busy.occurrence(0,in:newYork)),in:book,zone:newYork,now:now))
        XCTAssertNil(AgendaOpenings(try XCTUnwrap(pinned.occurrence(0,in:newYork)),in:book,zone:newYork,now:now))
        let later=try XCTUnwrap(proposal.choices.first{$0.start>second.when})
        XCTAssertEqual(later.start,second.when.addingTimeInterval(80*60))
        XCTAssertEqual(later.minutes,45)
        XCTAssertTrue(proposal.choices.allSatisfy{$0.end<=second.value.due!.instant(deadline:true)!})
        XCTAssertEqual(book.calendarBasis,before)
        XCTAssertEqual(book.agenda.queue,queue)
        XCTAssertNil(book.agenda.planHistory)
        var other=book
        other.account=account(owner,newID(),space)
        XCTAssertThrowsError(try proposal.apply(later,to:&other,now:now))
        other=book
        _=try other.schedule(.set(fixed,space:space))
        XCTAssertThrowsError(try proposal.apply(later,to:&other,now:now))
        XCTAssertThrowsError(try proposal.apply(later,to:&book,now:later.end))
        XCTAssertEqual(book.agenda.queue,queue)
        try proposal.apply(later,to:&book,now:now)
        let change=try XCTUnwrap(book.agenda.queue.last)
        XCTAssertEqual(change.call.basis,before)
        XCTAssertEqual(change.call.command.scope,.once)
        XCTAssertEqual(change.call.command.index,1)
        XCTAssertEqual(change.call.command.value?.due,second.value.due)
        XCTAssertEqual(change.call.command.value?.reminders,[15])
        XCTAssertEqual(change.projected.occurrence(0,in:newYork)?.state,.done)
        XCTAssertEqual(change.projected.occurrence(1,in:newYork)?.when,later.start)
        XCTAssertEqual(change.projected.occurrence(2,in:newYork)?.when,series.occurrence(2,in:newYork)?.when)
        XCTAssertEqual(book.events.first{$0.id==busy.id},busy)
        XCTAssertThrowsError(try proposal.apply(later,to:&book,now:now))
        XCTAssertEqual(book.agenda.queue.count,queue.count+1)
    }

    func testMovingOneDateOntoAnotherInTheSameSeriesRequiresAWarning() throws {
        var book=Notebook()
        let lesson=AgendaValue(kind:.class,title:"Lab",start:start,minutes:75,rule:AgendaRule(frequency:.daily,count:3))
        var series=try book.schedule(.set(lesson,space:local))
        let first=try XCTUnwrap(series.occurrence(0,in:newYork))
        let second=try XCTUnwrap(series.occurrence(1,in:newYork))
        var draft=AgendaDraft(series,first,scope:.once)
        XCTAssertFalse(draft.command.wouldOverlap(in:book,zone:newYork,originalEntry:series.id))
        draft.value.start=second.value.start
        XCTAssertTrue(draft.command.wouldOverlap(in:book,zone:tokyo,originalEntry:series.id))
        series=try book.schedule(.mark(.skipped,second))
        draft=AgendaDraft(series,try XCTUnwrap(series.occurrence(0,in:newYork)),scope:.once)
        draft.value.start=second.value.start
        XCTAssertFalse(draft.command.wouldOverlap(in:book,zone:newYork,originalEntry:series.id))
    }

    func testNoOpeningBeforeDeadlineOrOutsideStudyHoursNeverShortensTheTask() throws {
        var book=Notebook()
        let now=try XCTUnwrap(start.instant()).addingTimeInterval(-3600)
        var end=start
        end.minute=575
        var work=AgendaValue(kind:.task,title:"Hydrology",start:start,minutes:45,available:start,due:end,split:true)
        _=try book.schedule(.set(AgendaValue(kind:.exam,title:"Quiz",start:start,minutes:20,fixed:true),space:local))
        let saved=try book.schedule(.set(work,space:local))
        let task=try XCTUnwrap(saved.occurrence(0,in:newYork))
        let proposal=try XCTUnwrap(AgendaOpenings(task,in:book,zone:newYork,now:now))
        XCTAssertTrue(proposal.choices.isEmpty)
        XCTAssertThrowsError(try proposal.apply(WorkSlot(task.when,task.end),to:&book,now:now))
        XCTAssertEqual(book.events.first{$0.id==saved.id},saved)
        work.due=nil
        work.needs=[newID()]
        let blocked=try book.schedule(.set(work,id:saved.id,space:local,version:1))
        let next=try XCTUnwrap(AgendaOpenings(try XCTUnwrap(blocked.occurrence(0,in:newYork)),in:book,zone:newYork,now:now))
        XCTAssertTrue(next.needsWork)
        XCTAssertTrue(next.choices.isEmpty)
    }

    func testClockGapsRepetitionAndTimeZones() throws {
        let gap=AgendaStamp(day:"2027-03-14",zone:newYork.identifier,minute:125)
        XCTAssertNil(gap.instant())
        let adjusted=try XCTUnwrap(gap.instant(adjustGap:true))
        XCTAssertEqual(AgendaStamp(adjusted,zone:newYork).minute,185)
        let first=AgendaStamp(day:"2027-11-07",zone:newYork.identifier,minute:95)
        var later=first
        later.late=true
        XCTAssertTrue(first.ambiguous)
        let delayed=try XCTUnwrap(later.instant())
        XCTAssertEqual(delayed.timeIntervalSince(try XCTUnwrap(first.instant())),3600)
        XCTAssertEqual(AgendaStamp(delayed,zone:newYork),later)
        let allDay=AgendaStamp(day:gap.day,zone:gap.zone)
        let localDay=try XCTUnwrap(allDay.instant())
        XCTAssertEqual(allDay.instant(deadline:true)?.timeIntervalSince(localDay),23*3600)
        let abroad=try XCTUnwrap(allDay.instant(displayDayIn:tokyo))
        XCTAssertEqual(AgendaStamp(abroad,zone:tokyo,allDay:true).day,allDay.day)
        XCTAssertNotEqual(localDay,abroad)
        XCTAssertEqual(later.instant(displayDayIn:tokyo),delayed)
    }

    func testOvernightAndHardDeadlineStaySeparate() throws {
        let day=AgendaStamp(day:"2027-02-19",zone:newYork.identifier)
        let begin=try XCTUnwrap(day.instant())
        let window=DateInterval(start:begin,duration:86400)
        var value=AgendaValue(kind:.session,title:"Practice",start:AgendaStamp(begin.addingTimeInterval(-900),zone:newYork),
            minutes:30,due:AgendaStamp(day:"2027-02-20",zone:tokyo.identifier,minute:30))
        var book=Notebook()
        let item=try book.schedule(.set(value,space:local))
        let shown=try XCTUnwrap(book.events.agenda(in:window,zone:newYork).first)
        XCTAssertFalse(shown.isOverdue(at:begin))
        XCTAssertTrue(shown.isOverdue(at:try XCTUnwrap(value.due?.instant())))
        value.start=AgendaStamp(begin.addingTimeInterval(3600),zone:tokyo)
        let edit=try book.schedule(.set(value,id:item.id,space:local,version:1))
        let next=try XCTUnwrap(edit.occurrence(0,in:tokyo))
        XCTAssertEqual(shown.id,next.id)
        XCTAssertEqual(shown.value.due,next.value.due)
        XCTAssertEqual(next.when.timeIntervalSince(begin),3600)
        XCTAssertEqual(next.end.timeIntervalSince(next.when),1800)
    }

    func testMonthEndAndWeeklyIntervalsWithLimits() throws {
        let rule=AgendaRule(frequency:.monthly,count:4,monthEnd:true)
        let day=try XCTUnwrap(Calendar.civil.fromDay("2028-01-31"))
        XCTAssertEqual((0...4).compactMap{rule.date(from:day,index:$0)}.map(Calendar.civil.dayKey),
                        ["2028-01-31","2028-02-29","2028-03-31","2028-04-30"])
        let wed=try XCTUnwrap(Calendar.civil.fromDay("2027-01-06"))
        let twice=AgendaRule(frequency:.weekly,interval:2,weekdays:[1,3],until:"2027-02-01")
        XCTAssertEqual((0...5).compactMap{twice.date(from:wed,index:$0)}.map(Calendar.civil.dayKey),
                       ["2027-01-06","2027-01-18","2027-01-20","2027-02-01"])
    }

    func testGuestRestartMoveSkipAndUndoKeepCompletionAndExceptions() throws {
        let folder=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:folder)}
        let files=DeviceStore(directory:folder)
        var book=Notebook()
        var lesson=AgendaValue(kind:.class,title:"Water lab",start:start,rule:AgendaRule(count:8))
        var entry=try book.schedule(.set(lesson,space:local))
        entry=try book.schedule(.mark(.done,try XCTUnwrap(entry.occurrence(0,in:tokyo)),next:"Label samples"))
        entry=try book.schedule(.mark(.skipped,try XCTUnwrap(entry.occurrence(1,in:newYork))))
        let third=try XCTUnwrap(entry.occurrence(2,in:newYork))
        var moved=third.value
        moved.start.day="2027-04-01";moved.rule=nil
        entry=try book.schedule(.set(moved,id:entry.id,space:local,version:3,scope:.once,at:third))
        let april=try XCTUnwrap(moved.start.instant())
        XCTAssertEqual(entry.occurrences(in:DateInterval(start:april,duration:60),zone:tokyo).first?.id,third.id)
        let fourth=try XCTUnwrap(entry.occurrence(3,in:tokyo))
        lesson.start.day="2027-01-26"
        lesson.rule?.count=5
        entry=try book.schedule(.set(lesson,id:entry.id,space:local,version:4,scope:.future,at:fourth))
        XCTAssertEqual(entry.occurrence(7,in:newYork)?.value.start.day,"2027-02-23")
        XCTAssertNil(entry.occurrence(8,in:tokyo))
        book.agenda.zone=tokyo.identifier
        try files.write(book,session:nil)
        var next=try files.read(nil)
        XCTAssertEqual(next.agenda.zone,tokyo.identifier)
        XCTAssertEqual(next.events.first,entry)
        let original=try next.schedule(AgendaCommand(kind:.undo,id:entry.id,space:local,version:5,change:entry.last))
        XCTAssertEqual(original.occurrence(3,in:tokyo)?.original.day,"2027-01-25")
        XCTAssertEqual(original.occurrence(2,in:tokyo)?.value.start.day,"2027-04-01")
        XCTAssertEqual(original.occurrence(1,in:tokyo)?.state,.skipped)
        XCTAssertEqual(original.occurrence(0,in:tokyo)?.progress?.next,"Label samples")
        XCTAssertNil(original.last)
        XCTAssertTrue(try files.read(Session(owner:newID(),origin:"https://carry.test",token:newID())).events.isEmpty)
    }

    func testReceiptAndDeviceMustMatchOfflineQueue() throws {
        let owner=newID(),device=newID(),space=newID()
        var book=Notebook(account:account(owner,device,space))
        let value=AgendaValue(kind:.exam,title:"Water systems",start:start,fixed:true)
        let item=try book.schedule(.set(value,space:space))
        let pending=try XCTUnwrap(book.nextCalendarChange)
        try book.accept(account(owner,newID(),space))
        XCTAssertNil(book.nextCalendarChange)
        XCTAssertEqual(book.events.first,item)
        XCTAssertThrowsError(try book.accept(account(newID(),device,space)))
        try book.accept(account(owner,device,space))
        var receipt=Receipt(operation:pending.id,note:nil,review:nil,revision:nil,space:space,calendar:item.id,calendarVersion:2)
        let sent=account(owner,device,space,entries:[item])
        XCTAssertThrowsError(try book.acceptCalendar(pending,reply:Reply(data:sent,receipt:receipt)))
        XCTAssertEqual(book.nextCalendarChange,pending)
        receipt.calendarVersion=1
        XCTAssertThrowsError(try book.acceptCalendar(pending,reply:Reply(data:account(newID(),device,space),receipt:receipt)))
        try book.acceptCalendar(pending,reply:Reply(data:sent,receipt:receipt))
        XCTAssertNil(book.nextCalendarChange)
        XCTAssertEqual(book.events.first,item)
        XCTAssertThrowsError(try book.schedule(.set(value,id:item.id,space:space)))
    }

    func testInvalidAndPrivateItemsCannotAcceptProjectContent() throws {
        var book=Notebook()
        var hidden=AgendaValue(kind:.busy,title:"Personal",start:start,note:newID(),private:true)
        XCTAssertThrowsError(try book.schedule(.set(hidden,space:local)))
        hidden.note=nil;hidden.rule=AgendaRule(weekdays:[7])
        XCTAssertThrowsError(try book.schedule(.set(hidden,space:local)))
        hidden.rule=nil;hidden.start.minute=1440
        XCTAssertThrowsError(try book.schedule(.set(hidden,space:local)))
        XCTAssertTrue(book.events.isEmpty)
    }
}
