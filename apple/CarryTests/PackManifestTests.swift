import XCTest
@testable import Carry

extension LastBarTests {
    func testNewDraftReferencesInvalidateAnOlderManifestEvenAtTheSameNoteRevision()throws {
        let file=source(Data("Version one".utf8))
        var book=notebook([file])
        let original=try XCTUnwrap(book.current)
        let first=PackProposal(original,options:options,book:book)
        let pack=try first.prepare(book)
        XCTAssertTrue(pack.current(book))
        book.edit(text:"Pending changes")
        XCTAssertTrue(pack.current(book))
        let cite:SectionBlock=["kind":.string("annotation"),"id":.string(newID()),
            "evidence":.object(["file":.string(file.file),"revision":.string(file.revision)])]
        book.drafts[0].write.blocks=original.blocks+[cite]
        XCTAssertEqual(book.current?.revision,pack.revision)
        XCTAssertFalse(pack.current(book))
        XCTAssertThrowsError(try first.prepare(book))
        let updated=PackProposal(original,options:options,book:book)
        let staged=try updated.prepare(book)
        XCTAssertEqual(staged.entries.first?.meta.file,file.file)
        XCTAssertTrue(try XCTUnwrap(staged.entries.first).required)
        XCTAssertTrue(staged.current(book))
        XCTAssertEqual(book.local?.write.blocks?.last,cite)
        var extras=options
        extras.extra.insert(newID())
        let unavailable=PackProposal(original,options:extras,book:book)
        XCTAssertFalse(unavailable.fits)
        XCTAssertThrowsError(try unavailable.prepare(book))
    }

    func testSmallerOfferKeepsTaskDependenciesInsideSelectedProject()throws {
        let one=source(Data("Short reading".utf8)),otherID=newID()
        let missing=ProjectTask(title:"Recover page",note:note,source:SourceSpot(file:newID(),revision:"x",part:0,start:0,end:1))
        let smaller=ProjectTask(title:"Label the map",note:note,
            source:SourceSpot(file:one.file,revision:one.revision,part:0,start:0,end:2))
        let done=ProjectTask(title:"Completed",done:true,note:note)
        let other=Note(id:newID(),space:otherID,title:"Other class",blocks:[],revision:1,updatedAt:1,updatedBy:"iPad",device:device)
        let chosen=try XCTUnwrap(notebook([one]).current)
        func make(_ tasks:[ProjectTask])->Notebook {
            let current=Space(id:space,title:"Course",organization:Organization(tasks:tasks))
            let a=Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"2",devices:[],
                spaces:[Space(id:otherID,title:"Other course"),current],notes:[other,chosen],reviews:[],
                worker:Worker(status:"disabled",checkedAt:nil),library:ProjectLibrary(files:[one],closed:[],activity:[]),
                offlineUntil:Date().addingTimeInterval(3600).alertMS)
            return Notebook(account:a,selected:note)
        }
        var request=options
        request.task=missing.id
        let book=make([done,missing,smaller])
        let first=PackProposal(chosen,options:request,book:book)
        XCTAssertFalse(first.fits)
        let next=try XCTUnwrap(first.smaller(in:book,available:[:],free:2_000_000))
        XCTAssertEqual(next.options.task,smaller.id)
        XCTAssertEqual(next.note.space,space)
        XCTAssertEqual(next.options.departure,request.departure)
        XCTAssertEqual(next.options.allowance,10_000_000)
        XCTAssertEqual(next.options.minutes,25)
        XCTAssertEqual(next.options.goal,smaller.title)
        XCTAssertEqual(next.items.map{$0.meta.file},[one.file])
        XCTAssertEqual(next.delta,10_000_000-PackBudget.cost(one.bytes)-PackBudget.overhead)
        XCTAssertTrue(try next.prepare(book).current(book))
        XCTAssertNil(first.smaller(in:book,available:[:],free:0))
        let empty=make([done,missing])
        XCTAssertEqual(first.smaller(in:empty,available:[:],free:1_000_000)?.note.id,note)
    }

    func testRecheckIdentifiesEveryDamagedReadingAndEstimatesOnlyMissingBytes()throws {
        let disk=try folder()
        let a=Data("One".utf8),b=Data("Two".utf8),c=Data("Three".utf8)
        let files=[source(a),source(b),source(c)]
        let book=notebook(files)
        var request=options
        request.include=Set(files.map(\.file))
        var pack=try PackProposal(try XCTUnwrap(book.current),options:request,book:book).prepare(book)
        for item in pack.entries {
            let correct=item.meta.file==files[0].file ? a:item.meta.file==files[1].file ? b:c
            try correct.write(to:disk.original(item))
            pack.progress[item.key]=disk.checkedReceipt(item,in:pack)
        }
        XCTAssertEqual(pack.remainingEstimate,PackBudget.overhead)
        let first=try XCTUnwrap(pack.entries.first{$0.meta.file==files[0].file})
        let second=try XCTUnwrap(pack.entries.first{$0.meta.file==files[1].file})
        try FileManager.default.removeItem(at:disk.original(first))
        try Data("Bad".utf8).write(to:disk.original(second))
        for item in pack.entries {pack.progress[item.key]=disk.checkedReceipt(item,in:pack)}
        XCTAssertEqual(pack.failedReadings.count,2)
        XCTAssertEqual(pack.progress[first.key]?.issue,.missing)
        XCTAssertEqual(pack.progress[second.key]?.issue,.corrupt)
        XCTAssertNil(pack.progress[second.key]?.opened)
        XCTAssertEqual(pack.remainingEstimate,PackBudget.overhead+PackBudget.cost(a.count)+PackBudget.cost(b.count))
        let copy=try JSONDecoder().decode(StudyPack.self,from:JSONEncoder().encode(pack))
        XCTAssertEqual(copy.failedReadings,pack.failedReadings)
        XCTAssertEqual(copy.remainingEstimate,pack.remainingEstimate)
    }
}
