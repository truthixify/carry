import XCTest
@testable import Carry

extension AlertPlanTests {
    func testDeviceReportWarnsOnlyAboutOutstandingMismatchedRoutes() throws {
        var book=enabled()
        let now=date("2027-02-27T12:00:00Z"),peer=newID()
        let spec=AlertSpec(kind:.wake,title:"Harbor",day:"2027-03-01",weekdays:[1,3,5],count:3,
                           devices:[peer],alarm:true,overrideQuiet:true)
        let id=try add(spec,&book)
        let abroad=AlertPlan(book,now:now,local:tokyo)
        let requests=abroad.events.map{AlertRequestInfo(key:$0.id,at:$0.time.alertMS,alarm:true)}
        XCTAssertEqual(requests.count,3)
        let first=try XCTUnwrap(requests.first)
        var report=AlertWindow(device:peer,checked:now.alertMS,permission:.denied,alarms:.allowed,
                               next:first.at,requests:requests)
        book.alertJournal.local.windows=[report]
        func plan()->AlertPlan {AlertPlan(book,now:now,local:lagos)}
        let event=try XCTUnwrap(plan().events.first)
        XCTAssertNotEqual(event.time.alertMS,first.at)
        XCTAssertTrue(plan().olderRequests(book.alerts).isEmpty)
        XCTAssertEqual(plan().confirmation(event,for:peer,report:report),first)
        XCTAssertNil(plan().confirmation(event,for:"other",report:report))
        var denied=report
        denied.alarms = .denied
        XCTAssertNil(plan().confirmation(event,for:peer,report:denied))
        var once=spec.only(on:spec.day)
        once.minute=500
        try book.changeAlerts(.init(kind:.schedule,base:1,id:id,spec:once,future:false,single:true))
        let revised=try XCTUnwrap(plan().events.first)
        XCTAssertNil(plan().confirmation(revised,for:peer,report:report))
        XCTAssertEqual(plan().olderRequests(book.alerts),[OlderRequests(id:peer,count:1,next:first.at.asDate,checked:now)])
        let last=try XCTUnwrap(plan().events.last)
        try book.changeAlerts(.init(kind:.mark,items:[last.ref],action:.skip,at:now.alertMS))
        XCTAssertEqual(plan().olderRequests(book.alerts).first?.count,2)
        try book.changeAlerts(.init(kind:.cancel,base:2,id:id))
        XCTAssertEqual(plan().olderRequests(book.alerts).first?.count,3)
        XCTAssertEqual(AlertPlan(book,now:first.at.asDate).olderRequests(book.alerts).first?.count,2)
        report.requests=[]
        book.alertJournal.local.windows=[report]
        XCTAssertTrue(plan().olderRequests(book.alerts).isEmpty)
    }

    func testDeviceTrialFollowsLiveConfirmationAndIsNotShared() throws {
        var book=enabled()
        let now=date("2027-03-01T08:00:00Z"),time=now.addingTimeInterval(20)
        let trial=DeliveryTrial(alarm:false,at:time)
        book.alertJournal.trials=[trial]
        let plan=AlertPlan(book,now:now)
        let e=try XCTUnwrap(plan.events.first)
        let accepted=AlertRequestInfo(key:e.id,at:time.alertMS,alarm:false)
        var report=AlertWindow(checked:now.alertMS,permission:.allowed,alarms:.denied,next:time.alertMS,requests:[accepted])
        book.alertJournal.log(e.id,"Reminder accepted")
        XCTAssertEqual(book.alertJournal.trialState(trial,plan:plan),"Waiting for device")
        book.alertJournal.report=report
        XCTAssertEqual(book.alertJournal.trialState(trial,plan:plan),"Test scheduled on device")
        XCTAssertTrue(plan.sharedReport(report).requests.isEmpty)
        XCTAssertNil(plan.sharedReport(report).next)
        XCTAssertTrue(report.pending(at:time).isEmpty)
        XCTAssertEqual(book.alertJournal.trialState(trial,plan:AlertPlan(book,now:time)),"Test time passed. No delivery recorded.")
        report.permission = .denied
        book.alertJournal.report=report
        book.alertJournal.settings.permission = .denied
        XCTAssertEqual(book.alertJournal.trialState(trial,plan:AlertPlan(book,now:now)),"Notifications off · in Carry only")
        book.alertJournal.log(e.id,"observe",now:time)
        XCTAssertEqual(book.alertJournal.trialState(trial,plan:AlertPlan(book,now:time)),"App received the test")
    }

    func testSoundAndQuietChoicesAffectOnlyThisDevicesReminders() throws {
        var book=enabled()
        let now=date("2027-03-01T08:00:00Z")
        try add(.init(kind:.wake,title:"Harbor",day:"2027-03-02",devices:["local"],alarm:true),&book)
        try add(.init(kind:.reminder,title:"Tide",day:"2027-03-02",minute:480,devices:["local"]),&book)
        func plan()->AlertPlan {AlertPlan(book,now:now,local:.gmt)}
        let original=plan()
        let wake=try XCTUnwrap(original.batches.first{$0.alarm}),reminder=try XCTUnwrap(original.batches.first{!$0.alarm})
        XCTAssertTrue(original.reminderSound)
        XCTAssertFalse(original.passive)
        book.alertJournal.settings.muteHere=true
        XCTAssertFalse(plan().reminderSound)
        XCTAssertFalse(plan().passive)
        XCTAssertNotEqual(original.signature(reminder),plan().signature(reminder))
        let silent=plan().signature(reminder)
        book.alertJournal.settings.centerOnly=true
        book.alertJournal.settings.muteHere=nil
        XCTAssertTrue(plan().passive)
        XCTAssertFalse(plan().reminderSound)
        XCTAssertNotEqual(plan().signature(reminder),silent)
        XCTAssertEqual(original.signature(wake),plan().signature(wake))
        XCTAssertNil(book.alerts.preferences)
        let saved=try JSONDecoder().decode(AlertJournal.self,from:JSONEncoder().encode(book.alertJournal))
        XCTAssertTrue(saved.settings.centerOnly==true)
        book.alertJournal.settings.centerOnly=nil
        book.alertJournal.settings.permission = .quiet
        XCTAssertTrue(plan().passive)
        XCTAssertFalse(plan().reminderSound)
        XCTAssertEqual(plan().signature(wake),original.signature(wake))
        book.alertJournal.settings.permission = .denied
        XCTAssertEqual(plan().batches.map(\.first.ref),[wake.first.ref])
    }
}
