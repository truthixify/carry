import XCTest
@testable import Carry

final class CalendarFileTests:XCTestCase {
    let zone=TimeZone(identifier:"America/New_York")!
    let space=AgendaStore.local
    func sample(version:Int=0,overrides:String="",start:String="090000",cancel:Bool=false)->Data {
        let raw="""
        BEGIN:VCALENDAR
        VERSION:2.0
        X-WR-CALNAME:Rivers
        BEGIN:VEVENT
        UID:pencil-private@example.invalid
        SEQUENCE:\(version)
        SUMMARY:Hydro
         logy
        DTSTART;TZID=America/New_York:20270301T\(start)
        DURATION:PT50M
        RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5
        EXDATE;TZID=America/New_York:20270308T\(start)
        ATTENDEE:mailto:never-retain@example.invalid
        DESCRIPTION:Do not copy this
        BEGIN:VALARM
        ACTION:DISPLAY
        DESCRIPTION:No automatic alert
        END:VALARM
        END:VEVENT
        BEGIN:VEVENT
        UID:office
        SEQUENCE:\(version)
        SUMMARY:Meeting
        DTSTART;TZID=Asia/Tokyo:20270303T090000
        DTEND;TZID=Asia/Tokyo:20270303T100000
        \(cancel ? "STATUS:CANCELLED":"")
        END:VEVENT
        \(overrides)
        END:VCALENDAR
        """
        return Data(raw.replacingOccurrences(of:"\n",with:"\r\n").utf8)
    }
    func review(_ data:Data,_ book:Notebook)throws ->ICalendar.Review {
        let file=try ICalendar.File(data:data,zone:zone)
        return try ICalendar.Review(file,name:file.suggestedName,space:space,book:book,zone:zone)
    }
    func apply(_ review:ICalendar.Review,_ book:inout Notebook)throws {
        for command in try review.accepted(Set(review.entries.map(\.id)),book:book) {try book.schedule(command)}
    }
    func testSelectiveImportRevisionsCancellationsAndLocalExceptions() throws {
        var book=Notebook()
        let initial=try review(sample(),book)
        XCTAssertEqual(initial.entries.count,2)
        XCTAssertTrue(initial.notices.isEmpty)
        let first=try XCTUnwrap(initial.entries.first{$0.title=="Hydrology"})
        let selected=try initial.accepted([first.id],book:book)
        for change in selected {try book.schedule(change)}
        XCTAssertEqual(book.events.count,1)
        XCTAssertThrowsError(try initial.accepted([first.id],book:book))
        try apply(review(sample(),book),&book)
        XCTAssertEqual(book.events.count,2)
        let duplicate=try review(sample(),book)
        XCTAssertTrue(duplicate.entries.allSatisfy{$0.commands.isEmpty})
        var series=try XCTUnwrap(book.events.first{$0.segments[0].value.title=="Hydrology"})
        let text=String(decoding:try JSONEncoder().encode(book),as:UTF8.self)
        for value in ["example.invalid","Do not copy","No automatic alert","mailto:"] {XCTAssertFalse(text.contains(value))}
        XCTAssertEqual(series.occurrence(1,in:zone)?.state,.skipped)
        series=try book.schedule(.mark(.done,try XCTUnwrap(series.occurrence(0,in:zone))))
        let third=try XCTUnwrap(series.occurrence(2,in:zone))
        var local=third.value
        local.start.minute=13*60
        local.rule=nil
        series=try book.schedule(.set(local,id:series.id,space:space,version:series.version,scope:.once,at:third))
        let extra="""
        BEGIN:VEVENT
        UID:pencil-private@example.invalid
        SEQUENCE:2
        RECURRENCE-ID;TZID=America/New_York:20270315T100000
        DTSTART;TZID=America/New_York:20270315T120000
        END:VEVENT
        BEGIN:VEVENT
        UID:pencil-private@example.invalid
        SEQUENCE:2
        RECURRENCE-ID;TZID=America/New_York:20270322T100000
        DTSTART;TZID=America/New_York:20270322T110000
        END:VEVENT
        """
        let revision=sample(version:2,overrides:extra,start:"100000",cancel:true)
        let changes=try review(revision,book)
        XCTAssertTrue(changes.entries.first{$0.title=="Hydrology"}!.notices.contains{$0.contains("local exception")})
        XCTAssertTrue(changes.entries.contains{$0.confirmation=="Remove from schedule"})
        try apply(changes,&book)
        let saved=try XCTUnwrap(book.events.first{$0.id==series.id})
        XCTAssertEqual(saved.occurrence(0,in:zone)?.state,.done)
        XCTAssertEqual(saved.occurrence(1,in:zone)?.state,.skipped)
        XCTAssertEqual(saved.occurrence(2,in:zone)?.value.start.minute,13*60)
        XCTAssertEqual(saved.occurrence(3,in:zone)?.value.start.minute,11*60)
        XCTAssertEqual(saved.occurrence(4,in:zone)?.value.start.minute,10*60)
        XCTAssertEqual(book.events.filter{$0.removed != true}.count,1)
        XCTAssertTrue(try review(revision,book).entries.allSatisfy{$0.commands.isEmpty})
    }
    func testUnknownZoneAndUnsupportedRuleDoNotSilentlyMoveDates() throws {
        let body=String(decoding:sample(),as:UTF8.self)
        let raw=Data(body.replacingOccurrences(of:zone.identifier,with:"Custom/Campus").utf8)
        let initial=try ICalendar.File(data:raw,zone:zone)
        XCTAssertTrue(initial.requiresZone)
        XCTAssertEqual(initial.events.count,1)
        let agreed=try ICalendar.File(data:raw,zone:zone,allowFloating:true)
        XCTAssertEqual(agreed.events.count,2)
        XCTAssertEqual(agreed.events.first?.start?.zone,zone.identifier)
        let invalid=try ICalendar.File(data:Data(body.replacingOccurrences(of:"BYDAY=MO",with:"BYSETPOS=2").utf8),zone:zone)
        XCTAssertEqual(invalid.events.count,1)
        XCTAssertFalse(invalid.notices.isEmpty)
        XCTAssertThrowsError(try ICalendar.File(data:Data("BEGIN:VCALENDAR".utf8),zone:zone))
        XCTAssertThrowsError(try ICalendar.File(data:Data(count:2_000_001),zone:zone))
    }
    func testExportOmitsPrivateFieldsAndRoundTripsAcrossSpringClockChange() throws {
        var book=Notebook()
        try apply(review(sample(),book),&book)
        let cal=Calendar.agenda(zone)
        let date=try XCTUnwrap(cal.fromDay("2027-03-01"))
        let interval=DateInterval(start:date,end:try XCTUnwrap(cal.fromDay("2027-04-01")))
        let classID=try XCTUnwrap(book.events.first{$0.segments.first?.value.title=="Hydrology"}?.id)
        let title="Night, reeds; "+String(repeating:"🌿",count:32)
        let overnight=try book.schedule(.set(AgendaValue(kind:.session,title:title,goal:"Private aim",start:AgendaStamp(day:"2027-03-19",zone:"Asia/Tokyo",minute:1410),minutes:90),space:space))
        let allDay=try book.schedule(.set(AgendaValue(kind:.task,title:"Read syllabus",start:AgendaStamp(day:"2027-03-14",zone:zone.identifier)),space:space))
        let ids:Set<String>=[overnight.id,allDay.id,classID]
        let data=try ICalendar.Export(window:interval,zone:zone,titles:.standard).data(for:book.events,selected:ids)
        let text=String(decoding:data,as:UTF8.self)
        for key in ["Meeting","Hydrology","Rivers","Do not copy","ATTENDEE","Private aim",classID,"example.invalid"] {XCTAssertFalse(text.contains(key))}
        XCTAssertTrue(text.contains("RRULE:FREQ=WEEKLY"))
        XCTAssertTrue(text.contains("EXDATE;TZID=America/New_York:20270308T090000"))
        XCTAssertTrue(text.contains("BEGIN:VTIMEZONE"))
        XCTAssertTrue(text.components(separatedBy:"\r\n").allSatisfy{$0.utf8.count<=75})
        var restored=Notebook()
        try apply(review(data,restored),&restored)
        XCTAssertEqual(restored.events.count,3)
        XCTAssertEqual(restored.events.agenda(in:interval,zone:zone).filter{$0.state == .open}.count,6)
        let night=try XCTUnwrap(restored.events.first{$0.segments.first?.value.title==title})
        XCTAssertEqual(night.segments[0].value.minutes,90)
        XCTAssertEqual(night.segments[0].value.start.zone,"Asia/Tokyo")
        XCTAssertEqual(restored.events.first{$0.segments[0].value.title=="Read syllabus"}?.segments[0].value.start.day,"2027-03-14")
        if ProcessInfo.processInfo.environment["CARRY_EXPORT_CALENDAR_FIXTURE"]=="1" {
            let path=FileManager.default.temporaryDirectory.appending(path:"carry-fixture-"+newID()+".ics")
            try data.write(to:path,options:.withoutOverwriting)
            print("Invented calendar for independent reader "+path.path)
        }
    }
}
