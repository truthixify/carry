import XCTest
import PencilKit
@testable import Carry

final class TaskHandwritingTests:XCTestCase {
    private func notebook()throws ->(Notebook,ProjectTask,InkPage,String) {
        var sheet=InkPage()
        sheet.rank=1
        sheet.preview=try sheet.portable()
        let space=newID(),note=newID(),device=newID()
        let region=LectureValue.Region(page:sheet.id,stamp:sheet.stamp,x:250,y:200,width:250,height:100)
        let task=ProjectTask(title:"Measure the inlet",note:note,ink:region)
        var details=Organization()
        details.tasks=[task]
        let project=Space(id:space,title:"Tides",organization:details)
        let saved=Note(id:note,space:space,title:"Estuary",blocks:[.block("text",text:"Field work")],
                       revision:2,updatedAt:1,updatedBy:"iPad",device:device,pages:[InkPage(),sheet])
        let account=Account(version:1,owner:newID(),name:"Test reader",device:device,identity:"development",
                            cursor:"1",devices:[],spaces:[project],notes:[saved],reviews:[],
                            worker:Worker(status:"disabled",checkedAt:nil),
                            library:ProjectLibrary(inkTasks:true,closed:[],activity:[]))
        var book=Notebook(account:account)
        book.add(space:project,text:"Another draft")
        book.openDocument=book.selected
        return (book,task,sheet,space)
    }

    func testOpeningFromTaskAndLectureUsesTheSameRegionWithoutEditingTheNote()throws {
        var (book,task,page,space)=try notebook()
        let note=try XCTUnwrap(task.note),region=try XCTUnwrap(task.ink)
        let draft=book.local?.write
        let original=book.note(note)?.pages
        XCTAssertTrue(book.revealHandwriting(region,note:note,space:space))
        XCTAssertNil(book.openDocument)
        XCTAssertEqual(book.writing?[note],true)
        XCTAssertEqual(book.selected,note)
        XCTAssertEqual(book.activePage?.id,page.id)
        XCTAssertEqual(book.paperPosition?.relativeZoom ?? 0,3.6,accuracy:0.01)
        XCTAssertEqual(book.paperPosition?.center,CGPoint(x:288,y:256))
        let mark=HandwritingVisit(owner:book.owner,note:note,region:region)
        XCTAssertEqual(mark.area(owner:book.owner,note:note,page:page),CGRect(x:192,y:204.8,width:192,height:102.4))
        XCTAssertNil(mark.area(owner:newID(),note:note,page:page))
        XCTAssertNil(mark.area(owner:book.owner,note:newID(),page:page))
        XCTAssertNil(mark.area(owner:book.owner,note:note,page:page.duplicate()))
        let reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(reopened.activePage?.id,page.id)
        XCTAssertEqual(reopened.paperPosition,region.position)
        XCTAssertEqual(reopened.note(note)?.pages,original)
        XCTAssertEqual(reopened.drafts.count,1)
        XCTAssertEqual(reopened.drafts.first?.write,draft)
        XCTAssertEqual(reopened.account?.spaces.first?.organization?.tasks.first?.ink,region)
    }

    func testStaleHandwritingCannotMoveSelectionOverwriteLocalInkOrCrossProjects()throws {
        var (book,task,page,space)=try notebook()
        let note=try XCTUnwrap(task.note),region=try XCTUnwrap(task.ink)
        let initial=book.selected
        XCTAssertFalse(book.revealHandwriting(region,note:note,space:newID()))
        let invalid=LectureValue.Region(page:page.id,stamp:page.stamp,x:Int.max,y:0,width:Int.max,height:100)
        XCTAssertFalse(book.revealHandwriting(invalid,note:note,space:space))
        XCTAssertEqual(book.selected,initial)
        book.selected=note
        page.stamp=newID()
        book.put(page)
        let edit=book.local?.write
        book.selected=initial
        XCTAssertFalse(book.revealHandwriting(region,note:note,space:space))
        XCTAssertEqual(book.selected,initial)
        XCTAssertEqual(book.draft(note)?.write,edit)
        XCTAssertNil(book.paperPositions?[note]?[page.id])
        book.account?.library=ProjectLibrary(inkTasks:true,closed:[ClosedItem(space:space,title:"Tides",state:"archived",at:2,count:1)],activity:[])
        XCTAssertTrue(book.linkableSheets(note:note,space:space).isEmpty)
    }

    func testCompletingAndDetachingHaveDistinctRequestsAndDoNotTransmitDrawingBytes()throws {
        let (_,task,page,_)=try notebook()
        var done=task
        done.done=true
        let change=done.change(from:task)
        XCTAssertEqual(change["task"]?.object["ink"]?.object,task.ink?.fields)
        XCTAssertNil(change["removeInk"])
        let encoded=try JSONEncoder().encode(change)
        XCTAssertFalse(String(decoding:encoded,as:UTF8.self).contains(page.drawing.base64EncodedString()))
        done.ink=nil
        XCTAssertEqual(done.change(from:task)["removeInk"],.bool(true))
        XCTAssertNil(done.change(from:done)["removeInk"])
        XCTAssertNil(done.fields["ink"])
    }
}
