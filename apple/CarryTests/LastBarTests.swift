import XCTest
import PencilKit
import PDFKit
@testable import Carry

final class LastBarTests:XCTestCase {
    let owner=newID(),device=newID(),space=newID(),note=newID(),block=newID()
    var session:Session {Session(owner:owner,origin:"https://test.invalid",token:newID())}
    var options:PackOptions {PackOptions(goal:"Review fieldwork",wifiOnly:false)}
    func folder()throws->PackFiles {
        let root=FileManager.default.temporaryDirectory.appending(path:newID())
        addTeardownBlock{if FileManager.default.fileExists(atPath:root.path) {try FileManager.default.removeItem(at:root)}}
        let files=PackFiles(session,root:root)
        try files.prepare()
        return files
    }
    func source(_ data:Data,kind:String="text")->FileInfo {
        FileInfo(file:newID(),space:space,name:"Survey."+(kind=="pdf" ? "pdf":"txt"),revision:"101",
                 mime:kind=="pdf" ? "application/pdf":"text/plain",digest:data.sha256,provider:"local",
                 kind:kind,searchable:"text",bytes:data.count,capturedAt:100,preview:false)
    }
    func notebook(_ files:[FileInfo])->Notebook {
        let original=Note(id:note,space:space,title:"Survey",blocks:[
            ["kind":.string("text"),"id":.string(block),"text":.string("We received forty responses.")]],
            revision:1,updatedAt:10,updatedBy:"iPhone",device:device)
        let account=Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"1",
            devices:[],spaces:[Space(id:space,title:"Course")],notes:[original],reviews:[],
            worker:Worker(status:"disabled",checkedAt:nil),library:ProjectLibrary(files:files,closed:[],activity:[]),
            offlineUntil:Date().addingTimeInterval(3600).alertMS)
        return Notebook(account:account,selected:note)
    }
    func testTwentyFiveMinutesAndExactDataLimitIncludeEncodingAndPreviousDownloads()throws {
        var a=source(Data(repeating:65,count:1)),b=source(Data(repeating:66,count:1))
        a=FileInfo(file:a.file,space:space,name:a.name,revision:"101",mime:a.mime,digest:a.digest,provider:"local",kind:"text",searchable:"text",bytes:6_000_000,capturedAt:10,preview:false)
        b=FileInfo(file:b.file,space:space,name:b.name,revision:"101",mime:b.mime,digest:b.digest,provider:"local",kind:"text",searchable:"text",bytes:2_000_000,capturedAt:10,preview:false)
        let book=notebook([a,b])
        var settings=options
        settings.include=[a.file];settings.extra=[b.file]
        let big=PackProposal(book.current!,options:settings,book:book)
        XCTAssertEqual(big.options.minutes,25)
        XCTAssertLessThan(big.delta,0)
        XCTAssertEqual(big.estimate,10_842_796)
        XCTAssertThrowsError(try big.prepare(book))
        let required=try XCTUnwrap(big.items.first{$0.required})
        let smaller=PackProposal(book.current!,options:settings,book:book,available:[required.key:a.bytes])
        XCTAssertEqual(smaller.bytesHere,6_000_000)
        XCTAssertEqual(smaller.bytesNeeded,2_000_000)
        XCTAssertTrue(smaller.fits)
        settings.extra=[];settings.allowance=PackBudget.cost(a.bytes)+PackBudget.overhead
        let exact=PackProposal(book.current!,options:settings,book:book)
        XCTAssertEqual(exact.delta,0)
        XCTAssertTrue(exact.fits)
        settings.allowance-=1
        XCTAssertFalse(PackProposal(book.current!,options:settings,book:book).fits)
        settings=options;settings.include=[newID()]
        XCTAssertFalse(PackProposal(book.current!,options:settings,book:book).fits)
    }
    func testPrefixIntegrityDamagedFileRecoveryAndKeepingAnOlderPack()throws {
        let disk=try folder()
        let bytes=Data(repeating:65,count:PackBudget.chunk+500)
        let file=source(bytes),book=notebook([file])
        var request=options;request.include=[file.file]
        var pack=try PackProposal(book.current!,options:request,book:book).prepare(book)
        let item=try XCTUnwrap(pack.entries.first)
        func slice(_ offset:Int)->DownloadedPart {
            let data=Data(bytes.dropFirst(offset).prefix(PackBudget.chunk))
            return DownloadedPart(file:file.file,revision:file.revision,offset:offset,total:bytes.count,hash:data.sha256,data:data)
        }
        let first=slice(0)
        pack.progress[item.key]=try disk.append(first,for:item,in:pack)
        let reopened=try JSONDecoder().decode(StudyPack.self,from:JSONEncoder().encode(pack))
        XCTAssertEqual(disk.prefix(item,in:reopened),first.data)
        XCTAssertThrowsError(try disk.append(first,for:item,in:reopened))
        XCTAssertThrowsError(try disk.finish(item,in:reopened))
        try Data(repeating:66,count:first.data.count).write(to:disk.partial(item,pack:pack.id))
        XCTAssertTrue(disk.prefix(item,in:pack).isEmpty)
        pack.progress[item.key]=try disk.append(first,for:item,in:pack)
        pack.progress[item.key]=try disk.append(slice(first.data.count),for:item,in:pack)
        try disk.finish(item,in:pack)
        XCTAssertEqual(try disk.read(item),bytes)
        let second=try PackProposal(book.current!,options:request,book:book).prepare(book)
        try disk.remove([item],from:pack,keeping:[second])
        XCTAssertEqual(try disk.read(item),bytes)
        try Data([1,2,3]).write(to:disk.original(item))
        XCTAssertThrowsError(try disk.verify(item))
        try disk.remove([item],from:second,keeping:[])
        XCTAssertThrowsError(try disk.read(item)) {XCTAssertEqual($0 as? PackIssue,.missing)}
    }
    func testRealPDFDecodeExerciseOfflineAccessAndAccountBoundary()throws {
        let bytes=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:360,height:500)).pdfData{context in
            context.beginPage()
            ("Survey exercise" as NSString).draw(at:CGPoint(x:32,y:32),withAttributes:nil)
            context.beginPage()
        }
        let pdf=source(bytes,kind:"pdf")
        try PackFiles.decode(bytes,as:pdf)
        let bad=Data("invalid".utf8)
        XCTAssertThrowsError(try PackFiles.decode(bad,as:source(bad,kind:"pdf")))
        var book=notebook([pdf])
        let exercise=try XCTUnwrap(ShortItem(account:book.account!,note:book.current!,block:block,format:.exercise,
                   prompt:"How many responses?",seconds:60,expected:"40"))
        book.spare.items=[exercise]
        var request=options;request.exercise=exercise.id;request.include=[pdf.file]
        var pack=try PackProposal(book.current!,options:request,book:book).prepare(book)
        pack.update(.ready)
        try book.recordPack(pack)
        let restored=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertTrue(restored.validDrafts)
        try pack.localCheck(restored)
        let alerts=AlertPlan(restored).events.filter{$0.family == .offline}
        XCTAssertEqual(alerts.count,2)
        XCTAssertTrue(alerts.contains(where:{$0.ref.index==0 && $0.when==restored.pack(pack.id)?.options.departure}))
        book.account?.offlineUntil=Date().addingTimeInterval(-1).alertMS
        XCTAssertFalse(pack.hasAccess(book))
        XCTAssertThrowsError(try pack.localCheck(book))
        XCTAssertFalse(pack.belongs(to:nil))
        XCTAssertThrowsError(try book.recordPack(try Self.other()))
    }
    private static func other()throws->StudyPack {
        StudyPack(format:1,id:newID(),owner:newID(),space:newID(),note:newID(),revision:1,device:newID(),
            options:PackOptions(goal:"Another"),entries:[],exercise:nil)
    }
    func testInterruptedReservationIsChargedConservatively() throws {
        let book=notebook([])
        var pack=try PackProposal(book.current!,options:options,book:book).prepare(book)
        try pack.reserve(5000)
        XCTAssertThrowsError(try pack.reserve(5000))
        pack.update(.paused)
        XCTAssertEqual(pack.uncertain,5000)
        try pack.reserve(6000)
        pack.settle(TrafficBytes(sent:1200,received:3600,payloadSent:200,payloadReceived:2400),finished:true)
        XCTAssertEqual(pack.spent,4800)
        XCTAssertEqual(pack.remaining,10_000_000-9800)
        XCTAssertThrowsError(try pack.reserve(pack.remaining+1))
    }
}
