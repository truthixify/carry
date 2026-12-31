import XCTest
import PencilKit
@testable import Carry

final class InkSearchPagesTests:XCTestCase {
    private let device=newID(),owner=newID(),space=newID(),other=newID(),anchor=newID(),source=newID()
    private var page:InkPage={
        var page=InkPage()
        page.drawing=SampleHandwriting.river(y:620).dataRepresentation()
        return page
    }()
    private func sample(owner:String?=nil,device:String?=nil,sourceSpace:String?=nil)->Notebook {
        func entry(_ id:String,_ project:String,_ sheets:[InkPage])->Note {
            Note(id:id,space:project,title:"Fieldwork",blocks:[.block("text",text:"Record")],
                 revision:1,updatedAt:3,updatedBy:"Reader",device:self.device,pages:sheets)
        }
        let account=Account(version:1,owner:owner ?? self.owner,name:"Reader",device:device ?? self.device,
                            identity:"development",cursor:"a",devices:[],
                            spaces:[Space(id:space,title:"Fieldwork"),Space(id:other,title:"Fieldwork")],
                            notes:[entry(anchor,space,[]),entry(source,sourceSpace ?? space,[page]),entry(newID(),other,[page])],
                            reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
                            library:ProjectLibrary(closed:[],activity:[]),offlineUntil:Date().addingTimeInterval(300).alertMS)
        var book=Notebook(account:account)
        book.selected=anchor
        book.edit(text:"Unsent first draft")
        book.drafts[0].pending=book.drafts[0].write
        book.edit(text:"Later edit")
        return book
    }
    private func first(_ book:Notebook,from id:String?=nil)throws ->InkSearchPages.Match {
        let sheet=try XCTUnwrap(InkSearchPages(book,from:id ?? anchor,scope:.project).sheets.first)
        let region=try XCTUnwrap(InkRegion(page:sheet.page,visionRect:CGRect(x:0.18,y:0.31,width:0.5,height:0.09)))
        return .init(key:sheet.id,line:InkWord(source:region,language:"en",text:"Rivcr",confidence:0.5))
    }

    func testConsentAndExactLineKeepTheOriginalDraftAndItsQueuedVersion()throws {
        var book=sample()
        let anchorDraft=try XCTUnwrap(book.local)
        XCTAssertTrue(InkSearchPages(book,from:anchor,scope:.notebook).sheets.isEmpty)
        XCTAssertEqual(InkSearchPages(book,from:anchor,scope:.project).version.map(\.note),[source])
        let match=try first(book)
        XCTAssertFalse(book.visitReading(match,from:anchor,scope:.notebook))
        XCTAssertFalse(book.visitReading(match,from:anchor,scope:.project,insert:"   "))
        XCTAssertEqual(book.selected,anchor)
        XCTAssertTrue(book.visitReading(match,from:anchor,scope:.project,insert:"River bank"))
        XCTAssertEqual(book.selected,source)
        XCTAssertEqual(book.activePage?.drawing,page.drawing)
        XCTAssertEqual(book.paperPosition,match.line.source.position)
        XCTAssertEqual(book.sections.last?.bodyText,"River bank")
        XCTAssertEqual(InkRegion(block:try XCTUnwrap(book.sections.last)),match.line.source)
        XCTAssertEqual(book.draft(anchor)?.write,anchorDraft.write)
        XCTAssertEqual(book.draft(anchor)?.pending,anchorDraft.pending)
        let stored=try JSONEncoder().encode(book)
        XCTAssertFalse(String(decoding:stored,as:UTF8.self).contains("Rivcr"))
        let reopened=try JSONDecoder().decode(Notebook.self,from:stored)
        XCTAssertEqual(reopened.selected,source)
        XCTAssertEqual(reopened.paperPosition,match.line.source.position)
        let visit=HandwritingVisit(owner:owner,note:source,reading:match.line.source)
        XCTAssertEqual(visit.area(owner:owner,note:source,page:page),match.line.source.box)
        XCTAssertNil(visit.area(owner:owner,note:anchor,page:page))
        XCTAssertNil(visit.area(owner:newID(),note:source,page:page))
    }

    func testRejectedOnMovedRemovedArchivedExpiredOrDifferentEnrollment()throws {
        let match=try first(sample())
        var archived=sample()
        archived.account?.library=ProjectLibrary(closed:[ClosedItem(space:space,title:"Field",state:"archived",note:source,at:4,count:1)],activity:[])
        var expired=sample()
        expired.account?.offlineUntil=Date().addingTimeInterval(-1).alertMS
        var hidden=sample()
        hidden.account?.library=ProjectLibrary(closed:[ClosedItem(space:space,title:"Field",state:"archived",at:4,count:1)],activity:[])
        var removed=sample()
        removed.selected=source
        var erased=page
        erased.removed=true
        removed.put(erased)
        removed.selected=anchor
        var wrong=sample()
        wrong.drafts[0].write.owner=newID()
        for var book in [archived,hidden,expired,removed,wrong,sample(owner:newID()),sample(device:newID()),sample(sourceSpace:other)] {
            let initial=book.drafts.map(\.write)
            XCTAssertNil(InkSearchPages(book,from:anchor,scope:.project).sheet(for:match))
            XCTAssertFalse(book.visitReading(match,from:anchor,scope:.project,insert:"Unrelated"))
            XCTAssertEqual(book.drafts.map(\.write),initial)
            XCTAssertEqual(book.selected,anchor)
        }
    }

    func testLocalEditReplacesOldPageAndSearchOnlyJumpNeverWritesANote()throws {
        var book=sample()
        let old=try first(book)
        book.selected=source
        var local=page
        local.drawing=SampleHandwriting.river(y:140).dataRepresentation()
        local.stamp=newID()
        book.put(local)
        book.selected=anchor
        let index=InkSearchPages(book,from:anchor,scope:.project)
        XCTAssertNil(index.sheet(for:old))
        XCTAssertEqual(index.sheets.map(\.page),[local])
        let drafts=book.drafts.map(\.write)
        XCTAssertFalse(book.visitReading(old,from:anchor,scope:.project))
        let current=try first(book)
        XCTAssertTrue(book.visitReading(current,from:anchor,scope:.project))
        XCTAssertEqual(book.drafts.map(\.write),drafts)
        XCTAssertEqual(book.visiblePages,[local])
    }

    @MainActor func testGuestReadsOnlyThisNotebookAndFailedWriteRollsBackTheVisit()throws {
        let folder=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:folder)}
        let files=DeviceStore(directory:folder)
        try files.remember(.local)
        var sample=Notebook()
        sample.add()
        sample.put(page)
        sample.add()
        sample.put(page.duplicate())
        try files.write(sample,session:nil)
        let desk=Desk(files:files)
        let current=try XCTUnwrap(desk.book.selected)
        let index=InkSearchPages(desk.book,from:current,scope:.project)
        XCTAssertNil(index.project)
        XCTAssertEqual(index.sheets.map(\.id.note),[current])
        let reading=try first(desk.book,from:current)
        let location=folder.appending(path:"local.json")
        try FileManager.default.moveItem(at:location,to:folder.appending(path:"before.json"))
        try FileManager.default.createDirectory(at:location,withIntermediateDirectories:false)
        let before=desk.book.local?.write
        XCTAssertFalse(desk.openReading(reading,from:current,scope:.notebook,insert:"Correction"))
        XCTAssertNil(desk.paperVisit)
        XCTAssertEqual(desk.book.local?.write,before)
        XCTAssertNil(desk.book.paperPosition)
    }
}
