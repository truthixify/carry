import XCTest
@testable import Carry

extension ProjectMemoryTests {
    private func reading(_ row:MemoryResult)->MemoryPage {
        MemoryPage(owner:owner,device:device,catalog:policy(),facts:[],results:[row],
                   clarify:nil,notice:nil,operation:nil,checked:now.alertMS)
    }
    private func passage(_ note:Note,_ words:String,proof:String)->MemoryResult {
        let hit=SearchHit(space:note.space,project:"Delta",kind:"note",title:note.title,location:"Paragraph 1",
            archived:false,at:note.updatedAt,note:note.id,block:note.textBlock()?.id,revision:1,
            start:0,end:5,excerpt:Phrase(before:"",match:words,after:""))
        let link:SectionBlock=["kind":.string("note"),"space":.string(note.space),"note":.string(note.id),
            "revision":.int(1),"block":.string(note.textBlock()!.id),"start":.int(0),"end":.int(words.utf16.count)]
        return MemoryResult(hit:hit,link:link,proof:proof,reason:"Exact match",fact:nil,score:nil)
    }
    private func source(_ text:String,space:String)->Note {
        Note(id:newID(),space:space,title:"Count",blocks:[["kind":.string("text"),"id":.string(newID()),"text":.string(text)]],
             revision:1,updatedAt:now.alertMS,updatedBy:"iPad",device:device)
    }
    private func notebook(_ notes:[Note],other:String)->Notebook {
        Notebook(account:Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"c",devices:[],
            spaces:[Space(id:space,title:"Delta"),Space(id:other,title:"Delta")],notes:notes,reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
            library:ProjectLibrary(memory:policy(),closed:[],activity:[])))
    }
    func testCompareKeepsSelectedOrderAndOnlyChoosesOneOfTheTwo() {
        let other=newID()
        let items=[passage(source("Count 40",space:space),"Count 40",proof:"one"),
                   passage(source("Count 38",space:other),"Count 38",proof:"two"),
                   passage(source("Count 54",space:space),"Count 54",proof:"three")]
        var comparison=MemoryComparison()
        comparison.select("two",from:items)
        comparison.select("two",from:items)
        XCTAssertFalse(comparison.active)
        comparison.select("three",from:items)
        comparison.select("one",from:items)
        XCTAssertTrue(comparison.comparing)
        XCTAssertEqual(comparison.visible(items).map(\.id),["three","one"])
        XCTAssertTrue(comparison.visible(Array(items.prefix(2))).isEmpty)
        comparison.select("two",from:items)
        XCTAssertNil(comparison.chosen)
        comparison.select("one",from:items)
        XCTAssertEqual(comparison.visible(items).map(\.id),["one"])
    }
    func testMemoryResultsRequireTheRequestedScopeOriginalTextStampAndUnexpiredView() {
        let other=newID()
        let text="Count 38 📚",note=source(text,space:space)
        var book=notebook([note],other:other)
        let value=reading(passage(note,text,proof:"A"))
        let requested=MemoryCall(owner:owner,version:1,kind:"exact",fields:["spaces":.strings([space])])
        XCTAssertTrue(value.answers(requested,in:book))
        XCTAssertFalse(value.answers(MemoryCall(owner:owner,version:1,kind:"exact",fields:["spaces":.strings([other])]),in:book))
        XCTAssertFalse(value.answers(MemoryCall(owner:newID(),version:1,kind:"exact",fields:["spaces":.strings([space])]),in:book))
        XCTAssertTrue(value.usable(in:book,at:now))
        var checked=value
        checked.workspaceCursor=book.account?.cursor
        XCTAssertTrue(checked.answers(requested,in:book))
        checked.workspaceCursor="older"
        XCTAssertFalse(checked.answers(requested,in:book))
        XCTAssertFalse(checked.usable(in:book,at:now))
        XCTAssertFalse(value.usable(in:book,at:now.addingTimeInterval(61)))
        XCTAssertFalse(reading(passage(note,"Count 39 📚",proof:"A")).valid(in:book,at:now))
        book.account?.library?.memory=MemoryCatalog(version:1,stamp:"new",paused:false,excluded:[],preferences:[],connected:false,removing:0)
        XCTAssertFalse(value.usable(in:book,at:now))
        book.account=nil
        XCTAssertFalse(value.valid(in:book,at:now))
    }
    func testSourceMemoryClosesAfterConnectorRevocationOrRevisionChange() {
        var book=notebook([],other:newID())
        let file=newID()
        let spot=SourceSpot(file:file,revision:"7",part:2,start:0,end:5)
        let hit=SearchHit(space:space,project:"Delta",kind:"file",title:"Field guide",location:"Page 3",archived:false,at:now.alertMS,
            file:file,fileRevision:"7",source:spot,excerpt:Phrase(before:"",match:"Count",after:""))
        let link=spot.fields.setting("kind",.string("file")).setting("space",.string(space))
        let page=reading(MemoryResult(hit:hit,link:link,proof:"B",reason:"Exact match",fact:nil,score:nil))
        let bytes=Data("Count".utf8)
        let meta=FileInfo(file:file,space:space,name:"Guide.txt",revision:"7",mime:"text/plain",digest:bytes.sha256,
                          provider:"box-sample",kind:"text",searchable:"text",bytes:bytes.count,capturedAt:now.alertMS,preview:false)
        var grant=BoxSource(account:newID(),label:"Sample",item:newID(),grant:newID(),sample:true,folder:nil,
                            file:file,status:"active",space:space)
        book.account?.library?.files=[meta]
        book.account?.library?.box=[grant]
        XCTAssertTrue(page.valid(in:book,at:now))
        grant.status="revoked"
        book.account?.library?.box=[grant]
        XCTAssertFalse(page.valid(in:book,at:now))
        grant.status="renamed"
        book.account?.library?.box=[grant]
        XCTAssertTrue(page.valid(in:book,at:now))
        book.account?.library?.files=[]
        XCTAssertFalse(page.valid(in:book,at:now))
    }
}
