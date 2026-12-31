import XCTest
@testable import Carry

extension CalendarFileTests {
    private func returning(_ version:Int=2,extra:String="")->Data {
        let raw=String(decoding:sample(version:version,overrides:extra),as:UTF8.self)
        return Data(raw.replacingOccurrences(of:"EXDATE;TZID=America/New_York:20270308T090000\r\n",with:"").utf8)
    }
    private func exception(_ change:String,sequence:Int)->String {
        """
        BEGIN:VEVENT
        UID:pencil-private@example.invalid
        SEQUENCE:\(sequence)
        RECURRENCE-ID;TZID=America/New_York:20270322T090000
        \(change)
        END:VEVENT
        """
    }
    func testReturnedDatesAreOptInAndKeepCompletionsPersonalSkipsAndReminders() throws {
        var book=Notebook()
        let old=sample(version:1,overrides:exception("STATUS:CANCELLED",sequence:1))
        try apply(review(old,book),&book)
        var classEntry=try XCTUnwrap(book.events.first{$0.repeating})
        let id=classEntry.id
        func item(_ index:Int)throws->AgendaOccurrence {try XCTUnwrap(classEntry.occurrence(index,in:zone))}
        XCTAssertEqual(try item(3).state,.cancelled)
        var planned=classEntry.segments[0].value
        planned.reminders=[10,30]
        classEntry=try book.schedule(.set(planned,id:id,space:space,version:classEntry.version))
        classEntry=try book.schedule(.mark(.done,try item(0),next:"Read chapter two"))
        classEntry=try book.schedule(.mark(.skipped,try item(2),next:"Ask about the map"))
        let conflict=AgendaValue(kind:.busy,title:"Private appointment",start:try item(1).value.start,private:true)
        try book.schedule(.set(conflict,space:space))
        let data=returning(extra:exception("DTSTART;TZID=America/New_York:20270322T110000",sequence:2))
        let preview=try review(data,book)
        let update=try XCTUnwrap(preview.entries.first{$0.original?.id==id})
        XCTAssertEqual(update.returns.map{$0.item.index},[1,2,3])
        XCTAssertTrue(update.returns[0].overlaps)
        XCTAssertFalse(update.returns[2].overlaps)
        XCTAssertEqual(update.returns[2].item.value.start.minute,11*60)
        XCTAssertEqual(update.returns[2].reminders.map{Int($0.timeIntervalSince(update.returns[2].item.when))},[-1800,-600])
        XCTAssertFalse(update.notices.joined().contains(conflict.title))
        let ids=Set([update.returns[0].id,update.returns[2].id])
        XCTAssertThrowsError(try preview.accepted([],book:book,reopening:ids))
        XCTAssertThrowsError(try preview.accepted([update.id],book:book,reopening:[item(0).id]))
        var kept=book
        for op in try preview.accepted([update.id],book:kept) {try kept.schedule(op)}
        let unchanged=try XCTUnwrap(kept.events.first{$0.id==id})
        XCTAssertEqual(unchanged.history,classEntry.history)
        XCTAssertEqual(unchanged.occurrence(3,in:zone)?.state,.cancelled)
        XCTAssertEqual(unchanged.occurrence(1,in:zone)?.blocksTime,false)
        let chosen=try preview.accepted([update.id],book:book,reopening:ids)
        XCTAssertEqual(chosen.suffix(2).map(\.index),[1,3])
        for op in chosen {try book.schedule(op)}
        XCTAssertThrowsError(try preview.accepted([update.id],book:book,reopening:ids))
        let reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        let current=try XCTUnwrap(reopened.events.first{$0.id==id})
        XCTAssertEqual(reopened.events.count,3)
        XCTAssertEqual(Array(current.history.dropLast(2)),classEntry.history)
        XCTAssertEqual((0...4).compactMap{current.occurrence($0,in:zone)?.state},[.done,.open,.skipped,.open,.open])
        XCTAssertEqual(current.occurrence(2,in:zone)?.progress?.next,"Ask about the map")
        XCTAssertEqual(current.occurrence(3,in:zone)?.value.reminders,[10,30])
        XCTAssertTrue(try review(data,reopened).entries.first{$0.id==update.id}!.commands.isEmpty)
    }

    func testRemovedSeriesReusesItsIdentityAndHistoryOnlyOnReviewedNewerVersion() throws {
        var book=Notebook()
        try apply(review(sample(version:1),book),&book)
        var old=try XCTUnwrap(book.events.first{!$0.repeating})
        old=try book.schedule(.mark(.done,try XCTUnwrap(old.occurrence(0,in:zone)),next:"Check notes"))
        try apply(review(sample(version:2,cancel:true),book),&book)
        XCTAssertTrue(try review(sample(version:1),book).entries.allSatisfy{$0.commands.isEmpty})
        XCTAssertTrue(try review(sample(version:2,cancel:true),book).entries.allSatisfy{$0.commands.isEmpty})
        let preview=try review(sample(version:3),book)
        let restored=try XCTUnwrap(preview.entries.first{$0.original?.id==old.id})
        XCTAssertEqual(restored.confirmation,"Restore removed series")
        let commands=try preview.accepted([restored.id],book:book)
        XCTAssertEqual(commands.map(\.kind),[.undo,.set])
        XCTAssertTrue(commands.allSatisfy{$0.id==old.id})
        XCTAssertEqual(book.events.first{$0.id==old.id}?.removed,true)
        for change in commands {try book.schedule(change)}
        XCTAssertEqual(book.events.count,2)
        let current=try XCTUnwrap(book.events.first{$0.id==old.id})
        XCTAssertEqual(current.history,old.history)
        XCTAssertEqual(current.occurrence(0,in:zone)?.state,.done)
        XCTAssertEqual(current.segments.first?.value.source?.sequence,3)
        XCTAssertTrue(try review(sample(version:3),book).entries.first{$0.id==restored.id}!.commands.isEmpty)
    }

    func testImportPreviewBoundToExactOwnerDeviceAndProjectEvenWithEmptySchedules() throws {
        let owner=newID(),device=newID(),project=newID()
        func signed(_ identity:String,_ client:String,_ space:String)->Notebook {
            Notebook(account:Account(version:1,owner:identity,name:"Marsh",device:client,identity:"development",cursor:"cursor",
                devices:[],spaces:[Space(id:space,title:"River")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
                library:ProjectLibrary(calendar:[],closed:[],activity:[])))
        }
        var book=signed(owner,device,project)
        func preview(_ data:Data)throws->ICalendar.Review {
            try ICalendar.Review(ICalendar.File(data:data,zone:zone),name:"Rivers",space:project,book:book,zone:zone)
        }
        let proposal=try preview(sample(version:1))
        let ids=Set(proposal.entries.map(\.id))
        for other in [signed(newID(),device,project),signed(owner,newID(),project),signed(owner,device,newID()),Notebook()] {
            XCTAssertThrowsError(try proposal.accepted(ids,book:other))
        }
        for c in try proposal.accepted(ids,book:book){try book.schedule(c)}
        let original=try XCTUnwrap(book.events.first{!$0.repeating})
        let cancellation=try preview(sample(version:2,cancel:true))
        for c in try cancellation.accepted(ids,book:book){try book.schedule(c)}
        let back=try preview(sample(version:3))
        let selection=try XCTUnwrap(back.entries.first{$0.original?.id==original.id})
        XCTAssertTrue(book.agenda.undo.isEmpty)
        for c in try back.accepted([selection.id],book:book){try book.schedule(c)}
        let writes=book.agenda.queue.filter{$0.projected.id==original.id}
        XCTAssertEqual(writes.map{$0.call.command.kind},[.set,.remove,.undo,.set])
        XCTAssertEqual(writes[2].call.command.change,writes[1].id)
        XCTAssertEqual(writes.map(\.projected.version),[1,2,3,4])
        XCTAssertEqual(book.events.count,2)
        XCTAssertEqual(book.events.first{$0.id==original.id}?.occurrence(0,in:zone)?.state,.open)
    }
}
