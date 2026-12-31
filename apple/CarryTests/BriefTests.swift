import XCTest
@testable import Carry

extension DayPlannerTests {
    private func brief(in book:inout Notebook,kind:AlertSpec.Kind = .morning,minute:Int=420)throws -> AlertOccurrence {
        let id=newID()
        let spec=AlertSpec(kind:kind,title:"Daily check",day:day,minute:minute,zone:zone.identifier,travels:false,
            weekdays:[3,4],devices:["local"])
        try book.changeAlerts(.init(kind:.schedule,base:0,id:id,spec:spec,future:false))
        return try XCTUnwrap(AlertPlan(book,now:now,local:zone).events.first{$0.ref.id==id})
    }

    func testMorningUsesOnlyVisiblePrioritiesAndFeasibleTime()throws {
        var book=Notebook()
        let invisible=entry(.busy,480,45,"Private appointment")
        var priority=entry(.task,630,35,"Draft results")
        priority.priority=2
        priority.goal="Check the graph"
        priority.due=time(540)
        try book.schedule(.set(invisible,space:space))
        let work=try book.schedule(.set(priority,space:space))
        try book.schedule(.set(entry(.class,600,45,"Class"),space:space))
        try book.schedule(.set(entry(.exam,780,60,"Exam"),space:space))
        let second=try book.schedule(.set(entry(.task,800,20,"Proofread"),space:space))
        let event=try brief(in:&book)
        let saved=try XCTUnwrap(DailyBrief.current(book,event:event,now:now,local:zone,offline:true))
        XCTAssertEqual(saved.open.first?.entry,work.id)
        XCTAssertEqual(saved.nextAction(try XCTUnwrap(saved.open.first)),"Check the graph")
        XCTAssertEqual(saved.commitments.map{$0.value.title},["Class","Exam"])
        XCTAssertEqual(saved.warnings.map{$0.task.entry},[work.id])
        XCTAssertFalse(try XCTUnwrap(saved.warnings.first).overdue)
        let slot=try XCTUnwrap(saved.firstSession)
        XCTAssertEqual(slot.item.entry,second.id)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(slot.slots.first).start,try XCTUnwrap(time(525).instant()))
        XCTAssertFalse(saved.open.contains{$0.value.title==invisible.title})
        XCTAssertNil(saved.lastUpdate)
        XCTAssertTrue(saved.offline)
        book.agenda.preferences=DayPreferences(excluded:[space])
        let hidden=try XCTUnwrap(DailyBrief.current(book,event:event,now:now,local:zone))
        XCTAssertTrue(hidden.open.isEmpty && hidden.commitments.isEmpty && hidden.warnings.isEmpty)
        XCTAssertNil(hidden.firstSession)
        XCTAssertEqual(hidden.shortage,0)
    }

    func testPostponedReviewUsesNewStateAndRejectsStaleOrSkippedOccurrence()throws {
        var book=Notebook()
        let event=try brief(in:&book,kind:.evening,minute:1020)
        let complete=try book.schedule(.set(entry(.task,660,45,"Field work"),space:space))
        let skip=try book.schedule(.set(entry(.task,750,45,"Class notes"),space:space))
        var overdue=entry(.task,915,40,"Send to tutor")
        overdue.goal="Read the conclusion"
        overdue.due=time(960)
        try book.schedule(.set(overdue,space:space))
        let at=event.time.addingTimeInterval(1),until=at.addingTimeInterval(600)
        let first=try XCTUnwrap(DailyBrief.current(book,event:event,now:at))
        XCTAssertEqual(first.open.count,3)
        try book.changeAlerts(.init(kind:.mark,items:[event.ref],action:.snooze,at:at.alertMS,until:until.alertMS))
        XCTAssertNil(DailyBrief.current(book,event:event,now:at))
        try book.schedule(.mark(.done,try XCTUnwrap(complete.occurrence(0,in:zone))))
        try book.schedule(.mark(.skipped,try XCTUnwrap(skip.occurrence(0,in:zone))))
        var restored=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        let plan=AlertPlan(restored,now:until,local:.gmt)
        let updated=try XCTUnwrap(plan.events.first{$0.ref==event.ref})
        let latest=try XCTUnwrap(DailyBrief.current(restored,event:updated,now:until,local:.gmt))
        XCTAssertEqual(updated.time,until)
        XCTAssertEqual(latest.completed,1)
        XCTAssertEqual(latest.skipped,1)
        XCTAssertEqual(latest.open.map{$0.value.title},["Send to tutor"])
        XCTAssertTrue(try XCTUnwrap(latest.warnings.first).overdue)
        XCTAssertNil(latest.nextAction(try XCTUnwrap(first.open.first{$0.entry==complete.id})))
        XCTAssertNil(DailyBrief.current(restored,event:updated,now:updated.expiry))
        let tomorrow=try XCTUnwrap(plan.events.first{$0.ref.id==event.ref.id && $0.when>until})
        try restored.changeAlerts(.init(kind:.mark,items:[tomorrow.ref],action:.skip,at:until.alertMS))
        XCTAssertNil(DailyBrief.current(restored,event:tomorrow,now:until))
        XCTAssertNotNil(DailyBrief.current(restored,event:updated,now:until))
        try restored.changeAlerts(.init(kind:.cancel,base:1,id:event.ref.id))
        XCTAssertNil(DailyBrief.current(restored,event:updated,now:until))
    }
}

extension AlertPlanTests {
    func testRecentMessageCannotSlipIntoQuietHoursOrOutliveExpiry()throws {
        var book=enabled()
        let at=date("2027-03-01T21:59:35Z")
        book.alertJournal.local.preferences=AlertPreferences(modes:["question":.immediate],quiet:[QuietPeriod(day:1)])
        for seconds in [40,120,36000] {
            book.alertJournal.local.messages.append(AlertMessage(id:newID(),category:.question,source:"thread",target:newID(),
                space:nil,note:nil,version:1,created:at.alertMS,expires:at.alertMS+Int64(seconds*1000),needed:true,active:true))
        }
        let next=AlertPlan(book,now:at,local:.gmt)
        XCTAssertEqual(next.batches.count,1)
        XCTAssertEqual(next.batches.first?.time,date("2027-03-02T07:00:00Z"))
        XCTAssertEqual(next.batches.first?.refs,[book.alerts.messages[2].ref])
        XCTAssertTrue(try XCTUnwrap(next.batches.first).held)
    }

    func testEndingOpenFocusReleasesOnlyOneCurrentGroupAcrossRelaunch()throws {
        var book=enabled()
        let start=date("2027-03-01T09:00:00Z")
        let item=try book.schedule(.set(AgendaValue(kind:.task,title:"Analyze",start:AgendaStamp(start,zone:.gmt)),space:AgendaStore.local))
        var program=try XCTUnwrap(item.occurrence(0,in:.gmt)).focusProgram
        program.mode = .open
        program.work=0
        func clock(_ seconds:Int64)->FocusAnchor {.init(wall:start.alertMS+seconds*1000,continuous:1000+seconds*1000)}
        try book.controlFocus(.init(kind:.start,program:program),now:clock(0))
        book.alertJournal.local.preferences=AlertPreferences(modes:["question":.immediate,"practice":.immediate])
        for i in 1...7 {
            let m=AlertMessage(id:newID(),category:i==1 ? .practice:.question,source:i==1 ? "practice":"thread",
                target:newID(),space:nil,note:nil,version:1,created:clock(Int64(i)).wall,
                expires:clock(i==3 ? 90:3600).wall,needed:true,active:i != 4)
            book.alertJournal.local.messages.append(m)
        }
        let messages=book.alerts.messages
        try book.changeAlerts(.init(kind:.mark,items:[messages[4].ref],action:.dismiss,at:clock(60).wall))
        try book.changeAlerts(.init(kind:.mark,items:[messages[5].ref],action:.read,at:clock(61).wall))
        book.alertJournal.accepted=[.init(token:newID(),refs:[messages[6].ref],at:clock(62).wall,
            expires:clock(3600).wall,alarm:false,snooze:10,signature:"own receipt")]
        XCTAssertTrue(AlertPlan(book,now:clock(100).wall.asDate,local:.gmt).batches.isEmpty)
        try book.controlFocus(.init(kind:.finish,progress:"Read",next:"List findings"),now:clock(180))
        let ready=AlertPlan(book,now:clock(181).wall.asDate,local:.gmt)
        XCTAssertEqual(ready.batches.count,1)
        let batch=try XCTUnwrap(ready.batches.first)
        XCTAssertEqual(batch.time,clock(190).wall.asDate)
        XCTAssertEqual(Set(batch.refs),Set(messages.prefix(2).map(\.ref)))
        XCTAssertTrue(batch.held)
        let copy=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(AlertPlan(copy,now:clock(184).wall.asDate,local:.gmt).batches,[batch])
        try book.changeAlerts(.init(kind:.mark,items:batch.refs,action:.dismiss,at:clock(190).wall))
        let later=AlertPlan(book,now:clock(191).wall.asDate,local:.gmt)
        XCTAssertTrue(later.batches.isEmpty)
        XCTAssertEqual(later.events.filter{batch.refs.contains($0.ref) && $0.needed && !$0.read}.count,2)
    }
}
