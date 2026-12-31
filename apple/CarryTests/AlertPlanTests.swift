import XCTest
@testable import Carry

final class AlertPlanTests:XCTestCase {
    let ny=TimeZone(identifier:"America/New_York")!
    let tokyo=TimeZone(identifier:"Asia/Tokyo")!
    let lagos=TimeZone(identifier:"Africa/Lagos")!
    func date(_ iso:String)->Date {ISO8601DateFormatter().date(from:iso)!}
    func enabled()->Notebook {
        var book=Notebook()
        book.alertJournal.settings=DeviceAlertSettings(notifications:true,alarms:true,permission:.allowed,alarmAccess:.allowed)
        return book
    }
    @discardableResult
    func add(_ spec:AlertSpec,_ book:inout Notebook)throws->String {
        let id=newID()
        try book.changeAlerts(.init(kind:.schedule,base:0,id:id,spec:spec,future:false))
        return id
    }
    func testWakeFollowsTravelFixedExamAndTwoIntentionalLeads()throws {
        var book=enabled()
        let week=AlertSpec(kind:.wake,title:"Wake",day:"2027-03-01",zone:lagos.identifier,weekdays:[1,3,5],
                           count:2,devices:["local"],alarm:true,overrideQuiet:true)
        try add(week,&book)
        let exam=AgendaValue(kind:.exam,title:"Exam",start:AgendaStamp(day:"2027-03-03",zone:lagos.identifier,minute:16*60),
                             fixed:true,reminders:[60,1440])
        let examSeries=try book.schedule(.set(exam,space:AgendaStore.local))
        let now=date("2027-02-28T12:00:00Z")
        let home=AlertPlan(book,now:now,local:lagos),away=AlertPlan(book,now:now,local:tokyo)
        let a=home.events.filter{$0.alarm},b=away.events.filter{$0.alarm}
        XCTAssertEqual(a.map(\.id),b.map(\.id))
        XCTAssertEqual(a.map(\.time),[date("2027-03-01T05:30:00Z"),date("2027-03-03T05:30:00Z")])
        XCTAssertEqual(b.map(\.time),[date("2027-02-28T21:30:00Z"),date("2027-03-02T21:30:00Z")])
        let leads=away.events.filter{$0.ref.id==examSeries.id}
        XCTAssertEqual(leads.map(\.time),[date("2027-03-02T15:00:00Z"),date("2027-03-03T14:00:00Z")])
        XCTAssertEqual(Set(leads.map(\.id)).count,2)
        XCTAssertEqual(home.events.filter{!$0.alarm}.map(\.time),leads.map(\.time))
    }

    func testOneSpringGapAndRepeatedHourUseChosenInstant()throws {
        var book=enabled()
        try add(.init(kind:.wake,title:"Spring",day:"2027-03-14",minute:150,devices:["local"],alarm:true),&book)
        try add(.init(kind:.wake,title:"Fall",day:"2027-11-07",minute:90,late:true,devices:["local"],alarm:true),&book)
        let spring=AlertPlan(book,now:date("2027-03-11T00:00:00Z"),local:ny)
        XCTAssertEqual(spring.batches.map(\.time),[date("2027-03-14T07:30:00Z")])
        XCTAssertTrue(spring.events[0].adjusted)
        let autumn=AlertPlan(book,now:date("2027-11-01T12:00:00Z"),local:ny)
        XCTAssertEqual(autumn.batches.map(\.time),[date("2027-11-07T06:30:00Z")])
    }

    func testQuietOvernightGroupsOnceAndBypassRequiresDeliberateAlarm()throws {
        var book=enabled()
        let prefs=AlertPreferences(quiet:[QuietPeriod(day:1)])
        try book.changeAlerts(.init(kind:.preferences,base:0,value:prefs))
        try add(.init(kind:.reminder,title:"First",day:"2027-03-01",minute:1340,devices:["local"]),&book)
        try add(.init(kind:.morning,title:"Brief",day:"2027-03-02",minute:360,devices:["local"]),&book)
        try add(.init(kind:.wake,title:"Wake",day:"2027-03-02",minute:370,devices:["local"],alarm:true,overrideQuiet:true),&book)
        let now=date("2027-03-01T21:50:00Z")
        let view=AlertPlan(book,now:now,local:.gmt)
        XCTAssertEqual(view.batches.map(\.time),[date("2027-03-02T06:10:00Z"),date("2027-03-02T07:00:00Z")])
        XCTAssertEqual(view.batches.map(\.members.count),[1,2])
        book.alertJournal.settings.alarmAccess = .denied
        let refused=AlertPlan(book,now:now,local:.gmt)
        XCTAssertEqual(refused.batches.count,1)
        XCTAssertEqual(refused.events.count,3)
        XCTAssertFalse(refused.batches[0].alarm)
    }
    func testWindowRollForwardShowsOneCatchUpAndDoesNotReplayOldPrompts()throws {
        var book=enabled()
        let rule=AlertSpec(kind:.wake,title:"Wake",day:"2027-03-01",weekdays:Array(1...7),devices:["local"],alarm:true)
        let id=try add(rule,&book)
        let now=date("2027-03-06T06:45:00Z")
        let plan=AlertPlan(book,now:now,local:.gmt,alarmLimit:2)
        XCTAssertEqual(plan.events.filter{$0.time<now}.count,1)
        XCTAssertEqual(plan.batches.count,2)
        XCTAssertEqual(plan.gap,date("2027-03-09T06:30:00Z"))
        let first=plan.batches[0].first
        try book.changeAlerts(.init(kind:.mark,items:[first.ref],action:.skip,at:now.alertMS))
        let rolled=AlertPlan(book,now:now,local:.gmt,alarmLimit:2)
        XCTAssertEqual(rolled.batches.map(\.time),[date("2027-03-08T06:30:00Z"),date("2027-03-09T06:30:00Z")])
        XCTAssertThrowsError(try book.changeAlerts(.init(kind:.mark,items:[first.ref],action:.snooze,at:now.alertMS,until:now.alertMS+600000)))
        try book.changeAlerts(.init(kind:.cancel,base:1,id:id))
        XCTAssertTrue(AlertPlan(book,now:now,local:.gmt).batches.isEmpty)
    }
    func testCatalogAndStableKeys(){
        XCTAssertEqual(Set(AlertFamily.allCases.map(\.title)).count,12)
        let ref=AlertRef(origin:.agenda,id:"11111111-1111-4111-8111-111111111111",version:3,index:2,lead:5)
        XCTAssertEqual(ref.key("owner"),"5159352e0268a6faed95be4f489f4ab91b678a3a94247022707871f864b2d9f8")
    }
    func testEarlierLeadKeepsTheExamTimeAndAnIndependentWarning() throws {
        var book=enabled()
        let prefs=AlertPreferences(quiet:[QuietPeriod(day:1,start:22*60,end:7*60)],zone:"UTC")
        try book.changeAlerts(.init(kind:.preferences,base:0,value:prefs))
        let exam=AgendaValue(kind:.exam,title:"Map test",start:AgendaStamp(day:"2027-03-02",zone:"UTC",minute:6*60),
                             fixed:true,reminders:[30,1440])
        let series=try book.schedule(.set(exam,space:AgendaStore.local))
        let plan=AlertPlan(book,now:date("2027-03-01T19:00:00Z"),local:.gmt)
        let occurrence=try XCTUnwrap(plan.events.first{$0.ref.lead==30})
        let earlier=try XCTUnwrap(plan.beforeQuiet(occurrence,series:series))
        XCTAssertEqual(earlier.time,date("2027-03-01T21:55:00Z"))
        let saved=try book.schedule(earlier.command)
        let next=try XCTUnwrap(saved.occurrence(0,in:.gmt))
        XCTAssertEqual(next.when,earlier.deadline)
        XCTAssertEqual(next.value.reminders,[485,1440])
        XCTAssertEqual(next.value.start,exam.start)
        XCTAssertThrowsError(try book.schedule(earlier.command))
        XCTAssertNil(plan.beforeQuiet(occurrence,series:saved))
    }

    func testRemoteRegistrationExpiresAndNeverSuppressesTimeBasedLocalReminders() throws {
        var book=enabled()
        let now=date("2027-03-01T06:00:00Z")
        let id=newID()
        book.alertJournal.settings.push=true
        book.alertJournal.pushUntil=now.alertMS+20000
        book.alertJournal.local.preferences=AlertPreferences(modes:["job":.immediate])
        book.alertJournal.local.messages=[AlertMessage(id:id,category:.job,source:"worker",target:newID(),
            space:nil,note:nil,version:1,created:now.alertMS,expires:now.alertMS+3600000,needed:false,active:true)]
        try add(.init(kind:.wake,title:"Morning",day:"2027-03-01",devices:["local"],alarm:true),&book)
        let registered=AlertPlan(book,now:now,local:.gmt)
        XCTAssertEqual(registered.batches.count,1)
        XCTAssertTrue(registered.batches[0].alarm)
        let expired=AlertPlan(book,now:now.addingTimeInterval(21),local:.gmt)
        XCTAssertEqual(expired.batches.count,2)
        XCTAssertEqual(expired.batches[0].first.ref.id,id)
    }

    func testHeldUpdatesFormOneBatchWithoutSettlingOpenWork() throws {
        var book=enabled()
        let now=Date()
        let entry=try book.schedule(.set(AgendaValue(kind:.task,title:"Read map",start:AgendaStamp(now,zone:.gmt)),space:AgendaStore.local))
        let program=try XCTUnwrap(entry.occurrence(0,in:.gmt)).focusProgram
        try book.controlFocus(.init(kind:.start,program:program))
        book.alertJournal.local.preferences=AlertPreferences(modes:["question":.immediate])
        for i in 1...3 {
            book.alertJournal.local.messages.append(AlertMessage(id:newID(),category:.question,source:"thread",target:newID(),
                space:nil,note:nil,version:i,created:now.alertMS+Int64(i*1000),expires:now.alertMS+(i==3 ? 120000:3600000),
                needed:true,active:true))
        }
        let plan=AlertPlan(book,now:now,local:.gmt)
        let batch=try XCTUnwrap(plan.batches.first{$0.members.count==2})
        XCTAssertTrue(batch.held)
        XCTAssertEqual(batch.time,plan.focusUntil)
        XCTAssertEqual(plan.batches.filter{$0.first.family == .focus}.count,1)
        try book.changeAlerts(.init(kind:.mark,items:batch.refs,action:.dismiss,at:batch.time.alertMS))
        let inbox=AlertPlan(book,now:batch.time.addingTimeInterval(1),local:.gmt)
        let ready=inbox.events.filter{$0.needed && $0.due(inbox.now)}
        XCTAssertEqual(ready.count,3)
        let questions=ready.filter{$0.family == .question}
        XCTAssertEqual(questions.count,2)
        XCTAssertEqual(Set(questions.map(\.ref)),Set(batch.refs))
        XCTAssertTrue(questions.allSatisfy{!$0.read && $0.mark?.history.last?.action=="dismiss"})
        let timer=try XCTUnwrap(ready.first{$0.family == .focus})
        XCTAssertFalse(timer.read)
        XCTAssertNil(timer.mark)
    }
}
