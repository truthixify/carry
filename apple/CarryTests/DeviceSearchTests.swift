import XCTest
@testable import Carry

final class DeviceSearchTests:XCTestCase {
    private let owner=newID(),device=newID(),a=newID(),b=newID(),note=newID(),block=newID(),other=newID()
    private let now=Date(timeIntervalSince1970:1_800_000_000)
    private let phrase="👩🏽‍🔬 Ōṣun · 学校 · مدرسة"
    private func source(_ identity:String?=nil,_ cursor:String="s.1")->Notebook {
        var removed=InkPage()
        removed.removed=true
        let visible=InkPage()
        let words:SectionBlock=["id":.string(block),"kind":.string("text"),"text":.string(phrase)]
        var hidden:SectionBlock = .block("sticker",text:"Removed paper")
        hidden["page"] = .string(removed.id)
        var sticker:SectionBlock = .block("sticker",text:"Visible paper")
        sticker["page"] = .string(visible.id)
        let entry=Note(id:note,space:a,title:"Sample",blocks:[
            words,hidden,sticker,.block("annotation",text:"A private response"),
            ["id":.string(newID()),"kind":.string("attachment"),"name":.string("No-longer-shared.pdf")],
            ["id":.string(newID()),"kind":.string("transcript"),"text":.string("Private transcript")],
            ["id":.string(newID()),"kind":.string("table"),"rows":.list([.strings(["Lemon","Plum"])])]],
            revision:7,updatedAt:now.alertMS,updatedBy:"iPad",device:device,pages:[visible,removed])
        let peer=Note(id:other,space:b,title:"Sample",blocks:[.block("text",text:"Second project · Ōṣun")],
                      revision:2,updatedAt:now.alertMS-2000,updatedBy:"iPhone",device:device)
        var org=Organization()
        org.tags=["important"]
        org.items[note]=Filing(tags:["coastal"])
        org.tasks=[ProjectTask(title:"Review fieldwork",due:"2027-02-01",note:note),
                   ProjectTask(title:"Hidden fieldwork",note:other)]
        let account=Account(version:1,owner:identity ?? owner,name:"Student",device:device,identity:"development",cursor:cursor,
                            devices:[],spaces:[Space(id:a,title:"Estuary",organization:org),Space(id:b,title:"Estuary")],
                            notes:[entry,peer],reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
                            offlineUntil:now.addingTimeInterval(600).alertMS)
        return Notebook(account:account,selected:note)
    }
    func testMyNotesShowsEveryProjectOnceAndUsesTheLocalVersion()throws {
        var book=source()
        book.edit(title:"Zinc",text:"Edited on the train")
        book.drafts[0].changed=now.addingTimeInterval(10)
        let library=try NoteLibrary(book,now:now)
        var options=NotesBrowser()
        XCTAssertEqual(library.results(options).map(\.id),[note,other])
        let row=try XCTUnwrap(library.rows.first)
        XCTAssertEqual(row.preview,"Edited on the train")
        XCTAssertEqual(row.pageCount,1)
        XCTAssertEqual(row.state,.local)
        XCTAssertNotEqual(row.project,library.rows.last?.project)
        options.order = .title
        XCTAssertEqual(library.results(options).map(\.id),[other,note])
        options.filter = .handwriting
        XCTAssertEqual(library.results(options).map(\.id),[note])
        options.browse(b)
        XCTAssertEqual(library.results(options).map(\.id),[other])
        options.browse()
        options.query="OSUN"
        XCTAssertEqual(library.results(options).map(\.id),[other])
        options.query="zinc train coastal"
        XCTAssertEqual(library.results(options).map(\.id),[note])
        for hidden in ["Private transcript","private response","No-longer-shared","Removed paper"] {
            options.query=hidden
            XCTAssertTrue(library.results(options).isEmpty)
        }
        XCTAssertEqual(book.selected,note)
        XCTAssertEqual(book.text,"Edited on the train")
    }

    func testMyNotesProtectsMissingProjectsAndKeepsRecoverableDraftsSeparate()throws {
        var book=source()
        book.edit(text:"Private local change")
        book.account?.library=ProjectLibrary(closed:[ClosedItem(space:a,title:"Archive",state:"archived",at:1,count:1)],activity:[])
        let library=try NoteLibrary(book,now:now)
        XCTAssertEqual(library.rows.map(\.id),[other])
        XCTAssertEqual(library.recovery,[note])
        XCTAssertTrue(library.results(NotesBrowser(query:"Private")).isEmpty)
        XCTAssertThrowsError(try NoteLibrary(book,now:now.addingTimeInterval(601)))
        book.account=source(newID()).account
        XCTAssertThrowsError(try NoteLibrary(book,now:now))
    }

    func testMyNotesKeepsUntitledGuestNotesAndPendingWork()throws {
        var guest=Notebook()
        guest.add()
        let first=guest.selected
        guest.add(text:"Deep water")
        let library=try NoteLibrary(guest)
        XCTAssertEqual(library.rows.count,2)
        XCTAssertTrue(library.rows.contains{$0.id==first && $0.title=="Untitled note"})
        XCTAssertEqual(library.results(.init(query:"water")).map(\.id),[try XCTUnwrap(guest.selected)])
        var book=source()
        book.edit(text:"Awaiting delivery")
        XCTAssertNotNil(book.queue())
        XCTAssertEqual(try NoteLibrary(book,now:now).rows.first(where:{$0.id==note})?.state,.waiting)
        book.drafts[0].queuedBy=nil
        XCTAssertEqual(try NoteLibrary(book,now:now).rows.first(where:{$0.id==note})?.state,.paused)
    }

    func testNotesGalleryRefreshesWhenInkIsRenderedAndKeepsTheSelectedPage()throws {
        var guest=Notebook()
        guest.add(title:"A graph")
        let first=InkPage()
        guest.put(first)
        let load=try NoteLibrary(guest)
        let row=try XCTUnwrap(load.rows.first)
        XCTAssertTrue(row.paperOnly)
        XCTAssertEqual(row.page?.id,first.id)
        XCTAssertTrue(guest.receivePreview(note:row.id,page:first.id,stamp:first.stamp,data:Data([1,2,3])))
        XCTAssertNotEqual(DeviceSearch.Stamp(guest),load.stamp)
        XCTAssertEqual(try NoteLibrary(guest).rows.first?.page?.preview,Data([1,2,3]))
        guest.edit(text:"Compare x to y")
        XCTAssertFalse(try XCTUnwrap(NoteLibrary(guest).rows.first).paperOnly)
        var removed=first
        removed.removed=true
        guest.put(removed)
        XCTAssertTrue(try NoteLibrary(guest).results(.init(filter:.handwriting)).isEmpty)
    }

    func testMovedDraftDoesNotBorrowPagesOrWordsFromTheNewSpace()throws {
        var book=source()
        let draft=Draft(write:Write(owner:owner,note:note,block:block,space:b,base:3,title:"Earlier draft",text:"For recovery"))
        book.drafts=[draft]
        let library=try NoteLibrary(book,now:now)
        XCTAssertEqual(library.recovery,[note])
        XCTAssertEqual(library.rows.map(\.id),[other])
        XCTAssertTrue(book.needsRecovery)
        XCTAssertTrue(book.pages.isEmpty)
        XCTAssertEqual(book.visibleSections.map(\.bodyText),["For recovery"])
    }

    func testOfflineSelectionUsesExactUnicodeOffsetsWithoutMixingSimilarProjects()throws {
        var book=source()
        let index=try DeviceSearch(book,now:now)
        let both=try index.find(.init(query:"OSUN",kind:.notes),now:now)
        XCTAssertEqual(both.hits.count,2)
        let match=try XCTUnwrap(index.find(.init(query:"\"OSUN\"",project:a),now:now).hits.first)
        XCTAssertEqual(match.phrase?.match,"Ōṣun")
        XCTAssertEqual(match.anchor?.selection.start,"👩🏽‍🔬 ".utf16.count)
        XCTAssertEqual(match.anchor?.selection.length,"Ōṣun".utf16.count)
        book.selected=other
        try book.openDeviceMatch(match,stamp:index.stamp,now:now)
        XCTAssertEqual(book.selected,note)
        XCTAssertEqual(book.openDocument,note)
        XCTAssertEqual(book.selections[note],match.anchor?.selection)
        XCTAssertEqual(book.documentCursor?[note]?.block,block)
        XCTAssertEqual(try index.find(.init(query:"مدرسة",project:a),now:now).hits.count,1)
        XCTAssertEqual(try index.find(.init(query:"学校",project:b),now:now).hits.count,0)
        XCTAssertTrue(try index.find(.init(query:"Second project",project:a),now:now).hits.isEmpty)
        XCTAssertEqual(try index.find(.init(query:"Estuary",kind:.projects),now:now).hits.count,2)
        XCTAssertEqual(try index.find(.init(query:"fieldwork",kind:.tasks),now:now).hits.count,1)
        XCTAssertEqual(try index.find(.init(query:"coastal",kind:.tags,project:a),now:now).hits.count,1)
        XCTAssertEqual(try index.find(.init(query:"Sample",from:now.alertMS-1000,until:now.alertMS+1000),now:now).hits.count,1)
        XCTAssertThrowsError(try index.find(.init(from:4,until:3),now:now))
        XCTAssertThrowsError(try index.find(.init(query:String(repeating:"🪶",count:121)),now:now))
    }
    func testTaskDueDayFollowsTheChosenZoneAndInvalidatesOldSearches()throws {
        var book=source()
        var region=AccountPreferences.device(zone:try XCTUnwrap(TimeZone(identifier:"Pacific/Kiritimati")))
        book.account?.library=ProjectLibrary(profile:SavedRegion(version:1,values:region),closed:[],activity:[])
        let index=try DeviceSearch(book,now:now)
        let start=try XCTUnwrap(region.calendar.fromDay("2027-02-01"))
        let end=try XCTUnwrap(region.calendar.fromDay("2027-02-02"))
        let day=DeviceSearch.Filter(query:"fieldwork",kind:.tasks,from:start.alertMS,until:end.alertMS)
        let task=try XCTUnwrap(index.find(day,now:now).hits.first)
        XCTAssertEqual(region.calendar.dayKey(try XCTUnwrap(task.at).asDate),"2027-02-01")
        region.zone="America/Los_Angeles"
        book.account?.library?.profile=SavedRegion(version:2,values:region)
        XCTAssertNotEqual(index.stamp,DeviceSearch.Stamp(book))
        XCTAssertTrue(try DeviceSearch(book,now:now).find(day,now:now).hits.isEmpty)
    }
    func testOfflineResultsExcludeAttachmentsAnnotationsClosedNotesAndRemovedSheets()throws {
        var book=source()
        let index=try DeviceSearch(book,now:now)
        for query in ["Removed paper","private","No-longer-shared.pdf","Hidden fieldwork","transcript"] {
            XCTAssertTrue(try index.find(.init(query:query),now:now).hits.isEmpty)
        }
        for query in ["Visible paper","Lemon","Plum"] {
            XCTAssertEqual(try index.find(.init(query:query),now:now).hits.count,1)
        }
        book.account?.library=ProjectLibrary(closed:[ClosedItem(space:a,title:"Archive",state:"archived",at:1,count:1)],activity:[])
        let closed=try DeviceSearch(book,now:now)
        XCTAssertTrue(try closed.find(.init(query:"OSUN",project:a),now:now).hits.isEmpty)
        XCTAssertEqual(try closed.find(.init(query:"OSUN"),now:now).hits.count,1)
    }
    func testLatestDraftOwnsTheResultAndAStaleTapNeverMovesOrOverwritesAnEdit()throws {
        var book=source()
        book.edit(text:"Updated 🪴 in Lagos")
        let index=try DeviceSearch(book,now:now)
        XCTAssertTrue(try index.find(.init(query:"OSUN",project:a),now:now).hits.isEmpty)
        let record=try XCTUnwrap(index.find(.init(query:"Lagos",kind:.drafts),now:now).hits.first)
        book.selected=other
        try book.openDeviceMatch(record,stamp:index.stamp,now:now)
        XCTAssertEqual(book.selected,note)
        XCTAssertEqual(book.text,"Updated 🪴 in Lagos")
        XCTAssertEqual(book.selections[note]?.start,"Updated 🪴 in ".utf16.count)
        XCTAssertNil(book.local?.pending)
        book.edit(text:"An entirely different observation.")
        let changed=book.text
        XCTAssertThrowsError(try book.openDeviceMatch(record,stamp:index.stamp,now:now))
        XCTAssertEqual(book.text,changed)
        var second=source(newID()),next=source(nil,"s.2")
        XCTAssertThrowsError(try second.openDeviceMatch(record,stamp:index.stamp,now:now))
        XCTAssertThrowsError(try next.openDeviceMatch(record,stamp:index.stamp,now:now))
        let future=now.addingTimeInterval(601)
        XCTAssertThrowsError(try index.find(.init(query:"Lagos"),now:future))
        XCTAssertThrowsError(try DeviceSearch(book,now:future))
    }
    func testGuestDraftReopensWithoutAnyAccountOrSearchFile()throws {
        var guest=Notebook()
        for index in 0..<47 {guest.add(title:"Field trip \(index)",text:"Minute \(index)")}
        let first=try XCTUnwrap(guest.selected)
        guest.add(title:"Another draft",text:"Still here")
        let index=try DeviceSearch(guest)
        let page=try index.find(.init(query:"trip"))
        XCTAssertEqual(page.hits.count,40)
        XCTAssertTrue(page.more)
        let rest=try index.find(.init(query:"trip",offset:40))
        XCTAssertEqual(rest.hits.count,7)
        XCTAssertFalse(rest.more)
        XCTAssertEqual(Set((page.hits+rest.hits).map(\.id)).count,47)
        let match=try XCTUnwrap(index.find(.init(query:"Minute 46")).hits.first)
        try guest.openDeviceMatch(match,stamp:index.stamp)
        XCTAssertEqual(guest.selected,first)
        XCTAssertEqual(guest.text,"Minute 46")
        XCTAssertEqual(guest.selections[first]?.length,9)
        XCTAssertNil(guest.account)
        guest.drafts[0].write.owner=newID()
        XCTAssertThrowsError(try DeviceSearch(guest))
    }
}
