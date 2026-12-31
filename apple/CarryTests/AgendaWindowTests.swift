import XCTest
@testable import Carry

final class AgendaWindowTests:XCTestCase {
    let zone=TimeZone(identifier:"Africa/Lagos")!
    let first=AgendaStamp(day:"2027-03-02",zone:"Africa/Lagos",minute:60)
    func testAllLayoutsShareOneSelectionAndRefuseDirectChangesToAnExam() throws {
        var book=Notebook()
        let lecture=AgendaValue(kind:.class,title:"Watershed",start:first,minutes:60,fixed:true,rule:AgendaRule(count:4))
        let single=try book.schedule(.set(lecture,space:AgendaStore.local))
        let slot=AgendaValue(kind:.session,title:"Reeds",start:first,minutes:40,due:first.shifted(days:2))
        let flexible=try book.schedule(.set(slot,space:AgendaStore.local))
        let original=try XCTUnwrap(flexible.occurrence(0,in:zone))
        var late=first.shifted(days:-1)!
        late.minute=1410
        let night=try book.schedule(.set(AgendaValue(kind:.rest,title:"Reading",start:late,minutes:105),space:AgendaStore.local))
        var selection=AgendaSelection(book)
        selection.day=first.day;selection.zone=zone
        for mode in AgendaLayout.allCases {
            selection.mode=mode
            selection.save(&book)
            let next=AgendaSelection(book)
            XCTAssertEqual(next,selection)
            let view=AgendaWindow(book,next)
            let items=view.day(selection.focus)
            XCTAssertEqual(Set(items.map(\.entry)),[single.id,flexible.id,night.id])
            XCTAssertEqual(view.overlaps.count,3)
            let pinned=try XCTUnwrap(items.first{$0.value.fixed})
            XCTAssertNil(view.moving(pinned,to:"2027-03-04",in:book))
            let draft=try XCTUnwrap(view.moving(original,to:"2027-03-04",in:book))
            XCTAssertEqual(draft.value.start.day,"2027-03-04")
            XCTAssertEqual(draft.value.due,slot.due)
            XCTAssertEqual(book.events.first{$0.id==flexible.id},flexible)
        }
        let split=try XCTUnwrap(AgendaDraft(flexible,original,scope:.series).splitCommand(after:15,resume:original.end))
        XCTAssertEqual(split.map{$0.value?.minutes},[15,25])
        XCTAssertEqual(split.map{$0.value?.due},[slot.due,slot.due])
        _=try book.schedule(.mark(.done,original))
        XCTAssertNil(AgendaWindow(book,selection).moving(original,to:"2027-03-09",in:book))
    }

    func testSpringWeekUsesSevenCivilDaysAndPreservesTheSelectedZone() throws {
        var book=Notebook()
        let newYork=TimeZone(identifier:"America/New_York")!
        var selection=AgendaSelection(book)
        selection.day="2027-03-14";selection.zone=newYork;selection.mode = .week
        XCTAssertEqual(selection.dates.count,7)
        XCTAssertEqual(selection.range.duration,167*3600)
        selection.step(1)
        XCTAssertEqual(selection.day,"2027-03-21")
        selection.mode = .month
        selection.save(&book)
        let next=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(AgendaSelection(next),selection)
        XCTAssertEqual(AgendaSelection(next).dates.count,31)
    }
}
