import XCTest
@testable import Carry

extension AlertPlanTests {
    func testAnExplicitClassReminderFollowsOnlyTheReopenedDateAndStaysPrivate() throws {
        var book=enabled()
        let start=AgendaStamp(day:"2027-03-01",zone:ny.identifier,minute:540)
        let source=AgendaSource(calendar:"Field timetable",uid:String(repeating:"a",count:64),sequence:1,
                               imported:1,fingerprint:String(repeating:"b",count:64))
        var value=AgendaValue(kind:.class,title:"Private seminar",start:start,minutes:50,
            rule:AgendaRule(frequency:.weekly,count:3),source:source,private:true)
        let now=date("2027-02-28T12:00:00Z")
        var series=try book.schedule(.set(value,space:AgendaStore.local))
        XCTAssertTrue(AlertPlan(book,now:now).events.isEmpty)
        let slot=try XCTUnwrap(series.occurrence(1,in:ny))
        value=slot.value
        value.rule=nil
        value.reminders=[30]
        series=try book.schedule(.set(value,id:series.id,space:series.space,version:series.version,scope:.once,at:slot))
        let active=AlertPlan(book,now:now,local:tokyo)
        XCTAssertEqual(active.batches.count,1)
        let old=try XCTUnwrap(active.events.first)
        XCTAssertEqual(old.ref.index,1)
        XCTAssertEqual(old.when,date("2027-03-08T13:30:00Z"))
        XCTAssertEqual(old.nativeActions,"open")
        XCTAssertTrue(old.privateEvent)
        XCTAssertFalse(old.title.contains(value.title))
        XCTAssertFalse(old.detail.contains(source.calendar))
        series=try book.schedule(.mark(.cancelled,try XCTUnwrap(series.occurrence(1,in:ny))))
        XCTAssertTrue(AlertPlan(book,now:now).batches.isEmpty)
        value.start.minute=660
        series=try book.schedule(.set(value,id:series.id,space:series.space,version:series.version,
                                      scope:.once,at:try XCTUnwrap(series.occurrence(1,in:ny))))
        XCTAssertTrue(AlertPlan(book,now:now).events.isEmpty)
        series=try book.schedule(.mark(.open,try XCTUnwrap(series.occurrence(1,in:ny))))
        let busy=AgendaValue(kind:.busy,title:"Private visit",start:start,reminders:[10],private:true)
        try book.schedule(.set(busy,space:AgendaStore.local))
        let updated=AlertPlan(book,now:now,local:lagos)
        XCTAssertEqual(updated.events.count,1)
        let batch=try XCTUnwrap(updated.batches.first)
        XCTAssertEqual(batch.time,date("2027-03-08T15:30:00Z"))
        XCTAssertEqual(batch.first.ref.version,series.version)
        XCTAssertEqual(batch.first.ref.lead,30)
        XCTAssertNotEqual(batch.first.id,old.id)
        var prefs=updated.prefs
        prefs.privatePreview=false
        XCTAssertEqual(batch.notificationBody(prefs),"Open Carry to review an update.")
        XCTAssertFalse(batch.label.contains(value.title))
        XCTAssertEqual(batch.category,"open")
    }

    func testProposedDeliveryUsesRealQuietWindowAndSystemLimitsWithoutChangingTheBook() throws {
        var book=enabled()
        let initial=AlertPreferenceRevision(book)
        let after=date("2027-02-28T23:00:00Z")
        let stamp=AgendaStamp(day:"2027-03-01",zone:lagos.identifier,minute:7*60+20)
        try book.schedule(.set(AgendaValue(kind:.class,title:"Lecture",start:stamp,reminders:[30]),space:AgendaStore.local))
        var prefs=book.alerts.prefs
        prefs.devices=[book.focusDevice]
        prefs.quiet=[QuietPeriod(day:1,start:0,end:7*60)]
        func preview()throws->AlertPreferenceReview {
            try XCTUnwrap(AlertPreferenceReview(prefs,from:initial,in:book,now:after,zone:lagos))
        }
        let proposed=try preview()
        XCTAssertEqual(Set(AlertFamily.allCases.map{proposed.route($0).id}).count,12)
        let route=proposed.route(.calendar)
        XCTAssertEqual(route.example?.ref.lead,30)
        XCTAssertEqual(route.example?.when,date("2027-03-01T05:50:00Z"))
        XCTAssertEqual(route.delivery,date("2027-03-01T06:00:00Z"))
        XCTAssertTrue(route.reason.hasPrefix("Held until"))
        XCTAssertEqual(proposed.badge,0)
        XCTAssertNil(book.alerts.preferences)
        XCTAssertTrue(book.alertJournal.accepted.isEmpty)
        XCTAssertTrue(book.alertJournal.queue.isEmpty)
        book.alertJournal.settings.disabled.insert(.calendar)
        XCTAssertEqual(try preview().route(.calendar).reason,"Off on this device")
        book.alertJournal.settings.disabled=[]
        book.alertJournal.settings.permission = .denied
        let denied=try preview()
        XCTAssertNil(denied.badge)
        XCTAssertNil(denied.route(.calendar).delivery)
        XCTAssertNotNil(denied.route(.calendar).example)
        XCTAssertEqual(denied.route(.calendar).reason,"Notifications off · in Carry only")
        prefs.modes["calendar"] = .inbox
        XCTAssertEqual(try preview().route(.calendar).reason,"Inbox only")
        prefs.modes["calendar"] = .muted
        XCTAssertEqual(try preview().route(.calendar).reason,"Muted")
        XCTAssertNil(book.alerts.preferences)
        let change=try XCTUnwrap(initial.change(prefs,in:book))
        try book.changeAlerts(change)
        XCTAssertEqual(book.alerts.prefs,prefs)
        XCTAssertNil(initial.change(prefs,in:book))
        XCTAssertNil(AlertPreferenceReview(prefs,from:initial,in:book))
        XCTAssertThrowsError(try book.changeAlerts(change))
    }

    func testDeliveryReviewBelongsToOneAccountDeviceAndAuthorizedProjects() throws {
        let owner=newID(),phone=newID(),pad=newID(),one=newID(),two=newID()
        func account(_ name:String,_ current:String)->Account {
            Account(version:1,owner:name,name:"Sea",device:current,identity:"development",cursor:"cursor",
                devices:[Device(id:phone,label:"iPhone",seen:12),Device(id:pad,label:"iPad",seen:13)],
                spaces:[Space(id:one,title:"River"),Space(id:two,title:"Marsh")],notes:[],reviews:[],
                worker:Worker(status:"disabled",checkedAt:nil))
        }
        var book=Notebook(account:account(owner,phone))
        book.alertJournal.settings=DeviceAlertSettings(notifications:true,permission:.allowed)
        let revision=AlertPreferenceRevision(book)
        var prefs=book.alerts.prefs
        prefs.devices=[pad]
        prefs.muted=[one];prefs.grouped=[two]
        let route=try XCTUnwrap(AlertPreferenceReview(prefs,from:revision,in:book))
        XCTAssertEqual(route.route(.calendar,space:one).mode,.muted)
        XCTAssertEqual(route.route(.calendar,space:two).mode,.digest)
        XCTAssertEqual(route.route(.calendar,space:two).reason,"Another device is responsible")
        XCTAssertEqual(route.route(.focus,space:one).mode,.immediate)
        XCTAssertEqual(route.route(.wake,space:two).mode,.immediate)
        XCTAssertNil(revision.change(prefs,in:Notebook(account:account(owner,pad))))
        XCTAssertNil(revision.change(prefs,in:Notebook(account:account(newID(),phone))))
        XCTAssertNil(revision.change(prefs,in:Notebook()))
        var invalid=prefs
        invalid.devices=[newID()]
        XCTAssertNil(revision.change(invalid,in:book))
        invalid=prefs;invalid.muted.append(newID())
        XCTAssertNil(revision.change(invalid,in:book))
        XCTAssertTrue(book.alertJournal.queue.isEmpty)
        try book.changeAlerts(try XCTUnwrap(revision.change(prefs,in:book)))
        XCTAssertEqual(book.alertJournal.queue.count,1)
        XCTAssertEqual(book.alertJournal.queue.first?.device,phone)
        XCTAssertEqual(book.alertJournal.queue.first?.call.owner,owner)
        XCTAssertEqual(book.alerts.prefs,prefs)
        XCTAssertNil(revision.change(prefs,in:book))
    }
}
