import XCTest
@testable import Carry

extension AlertPlanTests {
    func testOneDateKeepsOtherConfirmedKeysSkipAndCountWhenTraveling() throws {
        var book=enabled()
        let wake=AlertSpec(kind:.wake,title:"Harbor",day:"2027-03-01",zone:lagos.identifier,
                           weekdays:[1,3,5],count:4,devices:["local"],alarm:true,overrideQuiet:true)
        let id=try add(wake,&book)
        let now=date("2027-02-28T12:00:00Z")
        func preview(_ book:Notebook,_ zone:TimeZone)->AlertPlan {AlertPlan(book,now:now,local:zone)}
        let initial=preview(book,lagos).events
        XCTAssertEqual(initial.map(\.ref.index),[20270301,20270303,20270305,20270308])
        guard initial.count==4 else {return XCTFail("Incomplete schedule")}
        try book.changeAlerts(.init(kind:.mark,items:[initial[0].ref],action:.skip,at:now.alertMS))
        let rule=try XCTUnwrap(book.alerts.schedules.first)
        let change=try XCTUnwrap(AlertEdit(rule,ref:initial[1].ref,single:true))
        var once=try XCTUnwrap(change.initial)
        XCTAssertTrue(once.weekdays.isEmpty)
        XCTAssertNil(once.count)
        once.minute=495;once.title="Late arrival"
        let amend=try XCTUnwrap(change.change(once,in:book))
        try book.changeAlerts(amend)
        XCTAssertNil(change.change(once,in:book))
        XCTAssertThrowsError(try book.changeAlerts(amend))
        let away=preview(book,tokyo)
        XCTAssertEqual(away.events.map(\.ref.version),[1,2,1,1])
        XCTAssertEqual(away.batches.map(\.time),[date("2027-03-02T23:15:00Z"),date("2027-03-04T21:30:00Z"),date("2027-03-07T21:30:00Z")])
        XCTAssertEqual(away.events.filter{$0.ended}.map(\.id),[initial[0].id])
        XCTAssertEqual(Array(away.events.suffix(2).map(\.id)),Array(initial.suffix(2).map(\.id)))
        XCTAssertFalse(away.events.map(\.id).contains(initial[1].id))
        XCTAssertThrowsError(try book.changeAlerts(.init(kind:.mark,items:[initial[1].ref],action:.snooze,at:now.alertMS,until:now.alertMS+600000)))
        let after=try XCTUnwrap(book.alerts.schedules.first)
        let wed=try XCTUnwrap(away.events.first{$0.ref.index==20270303})
        XCTAssertEqual(AlertEdit(after,ref:wed.ref,single:true)?.initial,once)
        XCTAssertEqual(AlertEdit(after,ref:wed.ref,single:false)?.initial?.minute,390)
        let future=try XCTUnwrap(AlertEdit(after,ref:initial[2].ref,single:false))
        var next=try XCTUnwrap(future.initial)
        XCTAssertEqual(next.count,2)
        next.minute=420
        try book.changeAlerts(XCTUnwrap(future.change(next,in:book)))
        let saved=try JSONDecoder().decode(AlertJournal.self,from:JSONEncoder().encode(book.alertJournal))
        var restored=Notebook()
        restored.alertJournal=saved
        let home=preview(restored,lagos)
        XCTAssertEqual(home.events.map(\.ref.version),[1,2,3,3])
        XCTAssertEqual(home.batches.map(\.time),[date("2027-03-03T07:15:00Z"),date("2027-03-05T06:00:00Z"),date("2027-03-08T06:00:00Z")])
        XCTAssertEqual(home.events.first?.mark?.history.map(\.action),["skip"])
        XCTAssertEqual(home.batches.first?.first.id,wed.id)
        XCTAssertFalse(home.events.contains{$0.id==initial[2].id})
        try restored.changeAlerts(.init(kind:.cancel,base:3,id:id))
        XCTAssertTrue(preview(restored,lagos).batches.isEmpty)
        XCTAssertThrowsError(try restored.changeAlerts(.init(kind:.mark,items:[wed.ref],action:.snooze,at:now.alertMS,until:now.alertMS+600000)))
    }

    func testSkippedDayStaysSilentAndAnOpenEditorCannotReviveIt() throws {
        var book=enabled()
        let value=AlertSpec(kind:.reminder,title:"Morning",day:"2027-03-01",weekdays:[1,3,5],count:4,devices:["local"])
        let key=try add(value,&book)
        let now=date("2027-02-28T10:00:00Z")
        let slot=try XCTUnwrap(AlertPlan(book,now:now,local:lagos).events.first)
        let before=try XCTUnwrap(book.alerts.schedules.first)
        let prompt=try XCTUnwrap(AlertEdit(before,ref:slot.ref,single:true))
        var item=try XCTUnwrap(prompt.initial)
        item.day="2027-03-03"
        XCTAssertNil(prompt.change(item,in:book))
        item.day=value.day
        item.devices=["disconnected"]
        XCTAssertNil(prompt.change(item,in:book))
        item.devices=["local"]
        let request=try XCTUnwrap(prompt.change(item,in:book))
        try book.changeAlerts(.init(kind:.mark,items:[slot.ref],action:.skip,at:now.alertMS))
        XCTAssertNil(prompt.change(item,in:book))
        XCTAssertThrowsError(try book.changeAlerts(request))
        try book.changeAlerts(.init(kind:.schedule,base:1,id:key,spec:value,future:false))
        let next=AlertPlan(book,now:now,local:lagos)
        XCTAssertEqual(next.events.first?.id,slot.id)
        XCTAssertTrue(next.events.first?.ended==true)
        XCTAssertEqual(next.batches.map(\.first.ref.index),[20270303,20270305,20270308])
        XCTAssertEqual(book.alerts.marks.first?.history.count,1)
        XCTAssertThrowsError(try book.changeAlerts(.init(kind:.schedule,base:2,id:key,
                                                        spec:value.only(on:"2027-03-02"),future:false,single:true)))
    }

    func testOldRuleWithoutPerDateVersionsRetainsItsAcceptedIdentity() throws {
        var book=enabled()
        let spec=AlertSpec(kind:.reminder,title:"Earlier",day:"2027-03-01",weekdays:[1,3,5],count:4,devices:["local"])
        let legacy=AlertSchedule(id:newID(),version:7,segments:[spec])
        book.alertJournal.local.schedules=[legacy]
        let now=date("2027-02-28T10:00:00Z")
        let original=AlertPlan(book,now:now,local:lagos)
        XCTAssertEqual(original.events.map(\.ref.version),[7,7,7,7])
        let one=spec.only(on:"2027-03-03")
        try book.changeAlerts(.init(kind:.schedule,base:7,id:legacy.id,spec:one,future:false,single:true))
        try book.changeAlerts(.init(kind:.schedule,base:8,id:legacy.id,spec:one,future:false,single:true))
        XCTAssertEqual(book.alerts.schedules.first?.exceptions?.count,1)
        let first=try XCTUnwrap(original.events.first)
        try book.changeAlerts(.init(kind:.mark,items:[first.ref],action:.snooze,at:first.time.alertMS,until:first.time.alertMS+600000))
        let updated=AlertPlan(book,now:now,local:lagos)
        XCTAssertEqual(updated.events.map(\.ref.version),[7,9,7,7])
        XCTAssertEqual(updated.events.first?.time,first.time.addingTimeInterval(600))
        try book.changeAlerts(.init(kind:.schedule,base:9,id:legacy.id,spec:spec.starting(on:one.day),future:true))
        XCTAssertNil(book.alerts.schedules.first?.exceptions)
        XCTAssertEqual(AlertPlan(book,now:now,local:lagos).events.map(\.ref.version),[7,10,10,10])
    }
}
