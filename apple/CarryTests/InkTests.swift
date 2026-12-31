import XCTest
import PencilKit
import PDFKit
@testable import Carry

final class InkStorageTests: XCTestCase {
    private func makePage() throws -> InkPage {
        var page = InkPage()
        let points = [CGPoint(x:140,y:72),CGPoint(x:240,y:104),CGPoint(x:340,y:136)]
        let samples = points.enumerated().map { index,location in
            PKStrokePoint(location:location,timeOffset:Double(index)*0.15,size:CGSize(width:3,height:3),
                          opacity:1,force:0.4,azimuth:0,altitude:1)
        }
        let path = PKStrokePath(controlPoints:samples,creationDate:Date())
        let stroke = PKStroke(ink:PKInk(.pen,color:.black),path:path)
        page.drawing = PKDrawing(strokes:[stroke]).dataRepresentation()
        return page
    }

    func testSelectOverlappingStrokesAndOneLabelWithoutDragging()throws {
        var book=Notebook()
        book.add()
        var sheet=try makePage()
        let ink=try PKDrawing(data:sheet.drawing)
        sheet.drawing=PKDrawing(strokes:ink.strokes+ink.strokes).dataRepresentation()
        var next=InkPage();next.rank=1
        book.put(next);book.put(sheet)
        let label:SectionBlock=["id":.string(newID()),"kind":.string("sticker"),"page":.string(sheet.id),
            "text":.string("Fieldwork"),"x":.int(200),"y":.int(80),"width":.int(110),"height":.int(44)]
        var foreign=label
        foreign["id"] = .string(newID());foreign["page"] = .string(next.id)
        book.updateSections(book.sections+[label,foreign],command:"insert")
        let source=try PaperArrangement(from:book)
        var change=source
        try change.selectItems(from:source,ink:[1],labels:[label.key])
        XCTAssertEqual(change.group.count,2)
        XCTAssertEqual(change.group.labels,[label])
        XCTAssertThrowsError(try change.selectItems(from:source,ink:[2],labels:[]))
        XCTAssertThrowsError(try change.selectItems(from:source,ink:[],labels:[foreign.key]))
        XCTAssertEqual(change.selection,[1])
        XCTAssertEqual(change.objects,[label.key])
        try change.arrange(shift:CGSize(width:48,height:0))
        XCTAssertEqual(change.drawing.strokes[0].renderBounds.minX,ink.bounds.minX,accuracy:1)
        XCTAssertEqual(change.drawing.strokes[1].renderBounds.minX,ink.bounds.minX+48,accuracy:1)
        XCTAssertEqual(change.group.labels[0].paperFrame.minX,label.paperFrame.minX+48)
        XCTAssertThrowsError(try change.selectItems(from:source,ink:[0],labels:[]))
        try change.open(1)
        XCTAssertThrowsError(try change.selectItems(from:source,ink:[],labels:[]))
        XCTAssertTrue(change.objects.isEmpty && change.selection.isEmpty)
        try book.apply(change,from:source)
        XCTAssertEqual(book.sections.labels(on:next.id),[foreign])
    }

    func testMixedSelectionRotateScaleTransferAndConflict() throws {
        var book=Notebook()
        book.add()
        let sheet=try makePage()
        var other=InkPage();other.rank=1
        book.put(other)
        book.put(sheet)
        let label:SectionBlock=["id":.string(newID()),"kind":.string("sticker"),"page":.string(sheet.id),
            "text":.string("River level"),"x":.int(185),"y":.int(180),"width":.int(120),"height":.int(44)]
        let photo:SectionBlock=["id":.string(newID()),"kind":.string("attachment"),"format":.string("carry-file-1"),
            "page":.string(sheet.id),"name":.string("chart.png"),"file":.string(newID()),"revision":.string("3"),
            "mime":.string("image/png"),"digest":.string("sample"),"x":.int(172),"y":.int(230),"width":.int(130),"height":.int(64)]
        book.updateSections(book.sections+[label,photo],command:"insert")
        let base=try PaperArrangement(from:book)
        var edit=base
        edit.select(CGRect(x:78,y:50,width:310,height:288))
        XCTAssertEqual(edit.group.count,3)
        try edit.copy()
        try edit.open(1)
        try edit.paste()
        let undo=edit
        try edit.arrange(shift:CGSize(width:80,height:200),factor:1.5,turns:1)
        XCTAssertEqual(edit.group.count,3)
        let placed=try XCTUnwrap(edit.group.labels.first(where:{$0.kind=="sticker"}))
        XCTAssertEqual(placed.paperFrame.width,66,accuracy:1)
        XCTAssertEqual(placed.paperFrame.height,180,accuracy:1)
        XCTAssertEqual(placed.paperSize,30)
        XCTAssertEqual(placed.paperTurns,1)
        XCTAssertNotEqual(placed.key,label.key)
        XCTAssertEqual(edit.group.labels.last?.photoLink,photo.photoLink)
        XCTAssertNotEqual(edit.drawing,undo.drawing)
        XCTAssertEqual(undo.group.labels.first?.paperFrame,label.paperFrame)
        XCTAssertEqual(undo.group.labels.first?.paperTurns,0)
        XCTAssertThrowsError(try edit.arrange(shift:CGSize(width:987,height:0)))
        var stale=book
        stale.updateSections(stale.sections+[.block("text",text:"Newer")],command:"insert")
        XCTAssertThrowsError(try stale.apply(edit,from:base))
        XCTAssertEqual(stale.sections.last?.bodyText,"Newer")
        XCTAssertEqual(stale.visiblePages.last?.drawing,other.drawing)
        var cut=edit
        try cut.copy(cutting:true)
        XCTAssertThrowsError(try book.apply(cut,from:base))
        try cut.open(0)
        try cut.paste()
        XCTAssertEqual(cut.group.labels.first?.key,placed.key)
        try book.apply(edit,from:base)
        XCTAssertEqual(book.activePage?.id,other.id)
        XCTAssertEqual(book.visiblePages.first,sheet)
        XCTAssertEqual(book.sections.labels(on:sheet.id),[label,photo])
        XCTAssertEqual(book.sections.labels(on:other.id).count,2)
        let restored=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(restored.sections.labels(on:other.id).first,placed)
        let drawing=try PKDrawing(data:XCTUnwrap(restored.activePage?.drawing))
        XCTAssertEqual(drawing.strokes.count,1)
        XCTAssertEqual(drawing.bounds.midX,edit.drawing.bounds.midX,accuracy:1)
    }

    @MainActor func testToolsBookmarkAndUndoOnPaper() throws {
        let root=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let store=DeviceStore(directory:root)
        var book=Notebook()
        book.add()
        var page=try makePage()
        let raw=try PKDrawing(data:page.drawing)
        let note=try XCTUnwrap(book.selected)
        book.put(page)
        let place=PaperPosition(fullPage:false,relativeZoom:2,center:CGPoint(x:192,y:277))
        let bookmark=PaperBookmark(page:page.id,name:"Chart",position:place)
        book.bookmarks=[note:[bookmark]]
        let tools=InkTools()
        tools.pick(.blue)
        tools.width=4.5
        var preferences=tools.preferences
        preferences.toggle(tools.preset)
        preferences.squeeze = .favorite
        book.preferences=preferences
        try store.write(book,session:nil)
        var reopened=try store.read(nil)
        XCTAssertEqual(reopened.bookmarks?[note]?.first,bookmark)
        let fresh=InkTools()
        fresh.restore(try XCTUnwrap(reopened.preferences))
        fresh.perform(.eraser)
        XCTAssertEqual(fresh.tool,.eraser)
        fresh.perform(.eraser)
        XCTAssertEqual(fresh.tool,.pen)
        fresh.pick(.red)
        fresh.perform(fresh.squeeze)
        XCTAssertEqual(fresh.preset,tools.preset)
        let view=PaperViewport(frame:CGRect(x:0,y:0,width:600,height:720))
        view.display(page,tools:fresh)
        fresh.ruler=true
        view.display(page,tools:fresh)
        XCTAssertTrue(view.canvas.isRulerActive)
        fresh.ruler=false
        view.display(page,tools:fresh)
        var edits=[PKDrawing]()
        view.onEdit={edits.append($0)}
        for shape in InkShape.allCases {
            view.refine(shape)
            XCTAssertEqual(edits.last?.strokes.count,1)
            XCTAssertNotEqual(edits.last,raw)
            view.undo()
            XCTAssertEqual(edits.last,raw)
        }
        XCTAssertEqual(edits.count,8)
        view.redo()
        XCTAssertNotEqual(edits.last,raw)
        page.removed=true
        reopened.put(page)
        XCTAssertTrue(reopened.bookmarks?[note]?.isEmpty==true)
    }

    @MainActor func testWritingGuideMovesInPaperCoordinatesAndPreservesUndo()throws {
        let page=try makePage()
        let tools=InkTools()
        let view=PaperViewport(frame:CGRect(x:0,y:0,width:384,height:486))
        view.display(page,tools:tools)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        let original=try PKDrawing(data:page.drawing)
        var edits=0
        view.onEdit={_ in edits+=1}
        let previous=try XCTUnwrap(view.magnifyWritingArea())
        let start=view.visiblePaper
        XCTAssertEqual(start.width,768/2.5,accuracy:1)
        XCTAssertEqual(start.minY,0,accuracy:1)
        view.moveWritingArea(to:CGPoint(x:start.midX+100,y:start.midY+32))
        let second=view.visiblePaper
        XCTAssertEqual(second.minX,100,accuracy:1)
        XCTAssertEqual(second.minY,32,accuracy:1)
        view.frame=CGRect(x:0,y:0,width:560,height:360)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(view.visiblePaper.midX,second.midX,accuracy:1)
        XCTAssertEqual(view.visiblePaper.midY,second.midY,accuracy:1)
        view.moveWritingArea(to:CGPoint(x:1100,y:1150))
        XCTAssertEqual(view.visiblePaper.maxX,768,accuracy:1)
        XCTAssertEqual(view.visiblePaper.maxY,1024,accuracy:1)
        view.moveWritingArea(to:CGPoint(x:CGFloat.nan,y:100))
        XCTAssertEqual(view.visiblePaper.maxX,768,accuracy:1)
        XCTAssertEqual(edits,0)
        XCTAssertEqual(view.canvas.drawing,original)
        view.refine(.rectangle)
        XCTAssertNotEqual(view.canvas.drawing,original)
        view.jump(to:previous)
        view.undo()
        XCTAssertEqual(view.canvas.drawing,original)
        XCTAssertEqual(view.visiblePaper.width,768,accuracy:1)
    }

    func testReadingAndNewPaperPreferencesAreLocalAndDoNotCreateWrites()throws {
        let folder=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:folder)}
        let files=DeviceStore(directory:folder)
        var book=Notebook()
        book.add(text:"A")
        let first=book.newSheet
        XCTAssertEqual(first.paper,.ruled)
        book.put(first)
        book.preferredPaper = .dots
        var second=book.newSheet
        second.rank=1
        book.put(second,focus:false)
        let saved=book.local?.write
        book.rememberReading(second.id)
        try files.write(book,session:nil)
        var restored=try files.read(nil)
        XCTAssertEqual(restored.readingPage,second.id)
        XCTAssertEqual(restored.activePage?.id,first.id)
        XCTAssertEqual(restored.activePage?.paper,.ruled)
        XCTAssertEqual(restored.local?.write,saved)
        XCTAssertEqual(restored.newSheet.paper,.dots)
        XCTAssertEqual(Notebook().newSheet.paper,.ruled)
        restored.rememberReading("other")
        XCTAssertEqual(restored.readingPage,second.id)
        second.removed=true
        restored.put(second,focus:false)
        XCTAssertEqual(restored.readingPage,first.id)
        second.removed=false
        restored.put(second,focus:false)
        XCTAssertEqual(restored.readingPage,first.id)
        restored.add(text:"B")
        XCTAssertNil(restored.readingPage)
        XCTAssertEqual(restored.newSheet.paper,.dots)
    }

    func testPaperPositionIsLocalToOneNoteAndSheet() throws {
        let root = URL.temporaryDirectory.appending(path:newID())
        defer { try? FileManager.default.removeItem(at:root) }
        let store = DeviceStore(directory:root)
        var book = Notebook()
        book.add()
        let note = try XCTUnwrap(book.selected)
        var first = try makePage()
        var second = first.duplicate()
        second.rank = 1
        book.put(first)
        book.put(second)
        let write = try XCTUnwrap(book.local?.write)
        let changed = book.local?.changed
        let zoom = PaperPosition(fullPage:false,relativeZoom:2,center:CGPoint(x:330,y:440))
        let fit = PaperPosition(fullPage:true,relativeZoom:0.7,center:CGPoint(x:384,y:512))
        XCTAssertNil(book.paperPosition)
        XCTAssertFalse(book.rememberPaper(zoom,note:newID(),page:second.id))
        XCTAssertFalse(book.rememberPaper(zoom,note:note,page:first.id))
        XCTAssertTrue(book.rememberPaper(fit,note:note,page:second.id))
        XCTAssertFalse(book.rememberPaper(fit,note:note,page:second.id))
        book.focusPage(first)
        XCTAssertNil(book.paperPosition)
        XCTAssertTrue(book.rememberPaper(zoom,note:note,page:first.id))
        XCTAssertEqual(book.local?.write,write)
        XCTAssertEqual(book.local?.changed,changed)
        XCTAssertNil(book.local?.pending)
        try store.write(book,session:nil)
        var reopened = try store.read(nil)
        XCTAssertEqual(reopened.paperPosition,zoom)
        reopened.focusPage(second)
        XCTAssertEqual(reopened.paperPosition,fit)
        reopened.add()
        reopened.put(first)
        XCTAssertNil(reopened.paperPosition)
        reopened.selected = note
        first.removed = true
        reopened.put(first)
        XCTAssertNil(reopened.paperPositions?[note]?[first.id])
        XCTAssertEqual(reopened.paperPosition,fit)
    }

    func testPaperPositionStaysOutOfCopiesAndPendingSaves() throws {
        var guest = Notebook()
        guest.add()
        var page = try makePage()
        page.preview = try page.portable()
        guest.put(page)
        let position = PaperPosition(fullPage:false,relativeZoom:1.5,center:CGPoint(x:502,y:415))
        XCTAssertTrue(guest.rememberPaper(position,note:try XCTUnwrap(guest.selected),page:page.id))
        let account = Account(version:1,owner:newID(),name:"Sample",device:newID(),identity:"workos",
                              cursor:"1",devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        var signed = Notebook(account:account)
        signed.copyLocalNote(from:guest)
        XCTAssertNil(signed.paperPosition)
        let queued = try XCTUnwrap(signed.queue())
        let id = try XCTUnwrap(signed.activePage?.id)
        XCTAssertTrue(signed.rememberPaper(position,note:queued.note,page:id))
        XCTAssertEqual(signed.queue(),queued)
        let invalid = PaperPosition(fullPage:false,relativeZoom:.infinity,center:.zero)
        XCTAssertFalse(signed.rememberPaper(invalid,note:queued.note,page:id))
        XCTAssertEqual(signed.paperPosition,position)
        // A receipt and removal from the account leave no local note or view to restore.
        try signed.accept(account,receipt:Receipt(operation:queued.operation,note:queued.note,review:nil,revision:1))
        XCTAssertNil(signed.paperPositions?[queued.note])
    }

    @MainActor
    func testZoomAndPanRestoreWithoutEditingTheDrawing() throws {
        let page = try makePage()
        let frame = CGRect(x:0,y:0,width:384,height:500)
        let view = PaperViewport(frame:frame)
        let tools = InkTools()
        view.display(page,tools:tools)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        var edits = 0
        var positions:[PaperPosition] = []
        view.onEdit = { _ in edits += 1 }
        view.onPosition = { positions.append($0) }
        view.zoom(by:2)
        XCTAssertEqual(positions.count,1)
        view.canvas.setContentOffset(CGPoint(x:148,y:306),animated:false)
        view.scrollViewDidEndDragging(view.canvas,willDecelerate:true)
        XCTAssertEqual(positions.count,1)
        view.scrollViewDidEndDecelerating(view.canvas)
        XCTAssertEqual(positions.count,2)
        let saved = try XCTUnwrap(positions.last)
        XCTAssertEqual(saved.relativeZoom,2,accuracy:0.01)
        XCTAssertEqual(saved.center.x,340,accuracy:1)
        XCTAssertEqual(saved.center.y,556,accuracy:1)
        let restored = PaperViewport(frame:frame)
        restored.initialPosition = saved
        restored.onEdit = { _ in edits += 1 }
        restored.onPosition = { _ in XCTFail("A layout alone must not write to the device.") }
        restored.display(page,tools:tools)
        restored.setNeedsLayout()
        restored.layoutIfNeeded()
        XCTAssertEqual(restored.canvas.zoomScale,1,accuracy:0.01)
        XCTAssertEqual(restored.canvas.contentOffset.x,148,accuracy:1)
        XCTAssertEqual(restored.canvas.contentOffset.y,306,accuracy:1)
        restored.frame = CGRect(x:0,y:0,width:500,height:384)
        restored.setNeedsLayout()
        restored.layoutIfNeeded()
        let turned = try XCTUnwrap(restored.position)
        XCTAssertEqual(turned.relativeZoom,2,accuracy:0.01)
        XCTAssertEqual(turned.center.x,saved.center.x,accuracy:1)
        XCTAssertEqual(turned.center.y,saved.center.y,accuracy:1)
        XCTAssertEqual(restored.canvas.drawing,try PKDrawing(data:page.drawing))
        XCTAssertEqual(edits,0)
    }

    @MainActor
    func testFitPageAndFitWidthRemainDistinctOnResize() throws {
        let view = PaperViewport(frame:CGRect(x:0,y:0,width:384,height:540))
        let tools = InkTools()
        view.initialPosition = PaperPosition(fullPage:true,relativeZoom:1,center:CGPoint(x:384,y:512))
        view.display(try makePage(),tools:tools)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(view.canvas.zoomScale,0.5,accuracy:0.001)
        view.frame = CGRect(x:0,y:0,width:540,height:384)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(view.canvas.zoomScale,0.375,accuracy:0.001)
        XCTAssertEqual(view.canvas.contentOffset.x,-126,accuracy:1)
        view.fit(full:false)
        XCTAssertEqual(view.canvas.zoomScale,540/768.0,accuracy:0.001)
        XCTAssertFalse(try XCTUnwrap(view.position).fullPage)
        XCTAssertEqual(view.canvas.contentOffset.y,0,accuracy:1)
    }

    func testStoragePrecedesPreviewAndRejectsStaleRendering() throws {
        let directory = URL.temporaryDirectory.appending(path:newID())
        defer { try? FileManager.default.removeItem(at:directory) }
        let files = DeviceStore(directory:directory)
        var book = Notebook()
        book.add()
        let note = try XCTUnwrap(book.selected)
        var first = try makePage()
        book.put(first)
        try files.write(book,session:nil)
        book = try files.read(nil)
        XCTAssertEqual(try PKDrawing(data:XCTUnwrap(book.activePage?.drawing)).strokes.count,1)
        XCTAssertEqual(book.activePage?.preview,Data())
        let originalStamp = first.stamp
        first.paper = .grid
        first.stamp = newID()
        book.put(first)
        let png = try first.portable()
        XCTAssertFalse(book.receivePreview(note:note,page:first.id,stamp:originalStamp,data:png))
        XCTAssertTrue(book.receivePreview(note:note,page:first.id,stamp:first.stamp,data:png))
        XCTAssertEqual(UIImage(data:png)?.size,CGSize(width:1152,height:1536))
        XCTAssertEqual(book.activePage?.drawing,first.drawing)
        try files.write(book,session:nil)
        let reopened = try files.read(nil)
        XCTAssertEqual(reopened.activePage?.preview,png)
        XCTAssertEqual(reopened.activePage?.paper,.grid)
    }

    func testLocalNotebookRestoresExactOrderedSheetsAndActiveOriginal() throws {
        let directory = URL.temporaryDirectory.appending(path:newID())
        defer { try? FileManager.default.removeItem(at:directory) }
        let storage = DeviceStore(directory:directory)
        var book = Notebook()
        book.add()
        book.setWriting(true)
        let note = try XCTUnwrap(book.selected)
        let papers:[Paper] = [.ruled,.grid,.dots]
        let names = ["North bank","River mouth","Low tide"]
        for index in papers.indices {
            var page = try makePage()
            page.label = names[index]
            page.paper = papers[index]
            page.rank = Double(index)
            page.preview = try page.portable()
            book.put(page)
        }
        var first = book.pages[0], second = book.pages[1]
        let third = book.pages[2]
        first.rank = 1
        second.rank = 0
        book.put(first)
        book.put(second)
        var copy = third.duplicate()
        copy.rank = 3
        book.put(copy)
        first.removed = true
        book.put(first)
        XCTAssertEqual(book.visiblePages,[second,third,copy])
        first.removed = false
        book.put(first)
        try storage.write(book,session:nil)
        var reopened = try DeviceStore(directory:directory).read(nil)
        XCTAssertEqual(reopened.selected,note)
        XCTAssertEqual(reopened.writing?[note],true)
        XCTAssertEqual(reopened.activePage,first)
        XCTAssertEqual(reopened.visiblePages,[second,first,third,copy])
        for page in reopened.visiblePages {
            XCTAssertEqual(try PKDrawing(data:page.drawing).strokes.count,1)
            XCTAssertNotNil(UIImage(data:page.preview))
        }
        XCTAssertNotEqual(copy.id,third.id)
        copy.drawing = PKDrawing().dataRepresentation()
        copy.stamp = newID()
        copy.preview = try copy.portable()
        reopened.put(copy)
        try storage.write(reopened,session:nil)
        let updated = try storage.read(nil)
        XCTAssertEqual(updated.visiblePages,[second,first,third,copy])
        XCTAssertEqual(updated.activePage,copy)
        XCTAssertNotEqual(third.preview,copy.preview)
    }

    func testTerminationDuringSavePreparationKeepsExactDrawingAndLaterStrokeSeparate() async throws {
        let owner = newID()
        let account = Account(version:1,owner:owner,name:"Study",device:newID(),identity:"workos",cursor:"1",
                              devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        let session = Session(owner:owner,origin:"https://notes.test",token:newID())
        let directory = URL.temporaryDirectory.appending(path:newID())
        defer { try? FileManager.default.removeItem(at:directory) }
        let files = DeviceStore(directory:directory)
        var book = Notebook(account:account)
        book.add(title:"Pond")
        let first = try makePage()
        book.put(first)
        let requested = try XCTUnwrap(book.queue(prepareLater:true))
        XCTAssertNil(book.queue())
        var next = first
        next.stamp = newID()
        let drawing = try PKDrawing(data:first.drawing)
        next.drawing = PKDrawing(strokes:drawing.strokes+drawing.strokes).dataRepresentation()
        book.put(next)
        try files.write(book,session:session)
        var recovered = try files.read(session)
        let scheduled = try XCTUnwrap(recovered.pendingSaves(for:owner).first)
        XCTAssertEqual(scheduled,requested)
        let receipt = Receipt(operation:scheduled.operation,note:scheduled.note,review:nil,revision:1)
        XCTAssertThrowsError(try recovered.accept(account,receipt:receipt))
        let preview = try await InkRenderer.shared.preview(first)
        XCTAssertThrowsError(try recovered.preparePending(scheduled,page:next,image:preview))
        try recovered.preparePending(scheduled,page:first,image:preview)
        let ready = try XCTUnwrap(recovered.queue())
        XCTAssertEqual(ready.operation,requested.operation)
        XCTAssertEqual(ready.pages?.first?.drawing,first.drawing)
        XCTAssertEqual(ready.pages?.first?.preview,preview)
        XCTAssertTrue(recovered.activePage?.preview.isEmpty == true)
        try files.write(recovered,session:session)
        var retried = try files.read(session)
        XCTAssertEqual(retried.queue(),ready)
        try retried.accept(account,receipt:receipt)
        XCTAssertNil(retried.local?.pending)
        XCTAssertEqual(retried.local?.write.base,1)
        XCTAssertNotEqual(retried.local?.write.operation,ready.operation)
        XCTAssertEqual(try PKDrawing(data:XCTUnwrap(retried.activePage?.drawing)).strokes.count,2)
    }

    func testExplicitCopyAndUnconfirmedPagesSurviveReceipt() throws {
        var guest = Notebook()
        guest.add(title:"Pond",text:"Ripples")
        var page = try makePage()
        guest.put(page)
        let owner = newID()
        let account = Account(version:1,owner:owner,name:"Sample",device:newID(),identity:"workos",
                              cursor:"1",devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        var signed = Notebook(account:account)
        XCTAssertTrue(signed.pages.isEmpty)
        signed.copyLocalNote(from:guest)
        XCTAssertNotEqual(signed.selected,guest.selected)
        XCTAssertNotEqual(signed.activePage?.id,page.id)
        XCTAssertEqual(signed.activePage?.drawing,page.drawing)
        XCTAssertEqual(signed.text,"Ripples")
        XCTAssertNil(signed.queue())
        page = try XCTUnwrap(signed.activePage)
        let note = try XCTUnwrap(signed.selected)
        XCTAssertTrue(signed.receivePreview(note:note,page:page.id,stamp:page.stamp,data:try page.portable()))
        let queued = try XCTUnwrap(signed.queue())
        page.stamp = newID()
        page.drawing = PKDrawing().dataRepresentation()
        signed.put(page)
        XCTAssertEqual(signed.queue(),queued)
        let receipt = Receipt(operation:queued.operation,note:note,review:nil,revision:1)
        try signed.accept(account,receipt:receipt)
        XCTAssertEqual(signed.activePage?.drawing,page.drawing)
        XCTAssertEqual(signed.local?.write.base,1)
        XCTAssertNotEqual(signed.local?.write.operation,queued.operation)
        XCTAssertNil(signed.queue())
    }

    func testNewStrokeAfterLostReceiptCannotUndoConcurrentTyping() throws {
        let owner = newID(), noteID = newID(), block = newID(), space = newID()
        let session = Session(owner:owner,origin:"https://carry.test",token:newID())
        let directory = URL.temporaryDirectory.appending(path:newID())
        defer { try? FileManager.default.removeItem(at:directory) }
        let store = DeviceStore(directory:directory)
        func snapshot(_ revision:Int, _ text:String, pages:[InkPage] = []) -> Account {
            let note = Note(id:noteID,space:space,title:"River",
                            blocks:[["id":.string(block),"kind":.string("text"),"text":.string(text)]],
                            revision:revision,updatedAt:0,updatedBy:"iPad",device:"test",pages:pages)
            return Account(version:1,owner:owner,name:"Sample",device:"test",identity:"workos",cursor:"x",
                           devices:[],spaces:[],notes:[note],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        }
        var book = Notebook(account:snapshot(1,"Before"),selected:noteID)
        var first = try makePage()
        first.preview = try first.portable()
        book.put(first)
        let submitted = try XCTUnwrap(book.queue())
        var second = first.duplicate()
        second.rank = 1
        book.put(second)
        try store.write(book,session:session)
        var resumed = try store.read(session)
        XCTAssertEqual(resumed.queue(),submitted)
        let receipt = Receipt(operation:submitted.operation,note:noteID,review:nil,revision:3)
        let saved = snapshot(3,"Edited on web",pages:[first])
        try resumed.accept(saved,receipt:receipt)
        let next = try XCTUnwrap(resumed.queue())
        XCTAssertEqual(next.base,3)
        XCTAssertEqual(next.text,"Edited on web")
        XCTAssertEqual(next.pages,[second])
        XCTAssertNotEqual(next.operation,submitted.operation)
        XCTAssertEqual(resumed.visiblePages,[first,second])

        // A later edit to the same paragraph must use its original base for review.
        book.edit(text:"Typed on tablet")
        try book.accept(saved,receipt:receipt)
        XCTAssertEqual(book.local?.write.base,1)
        XCTAssertEqual(book.local?.write.text,"Typed on tablet")
        XCTAssertEqual(book.current?.textBlock()?.text,"Edited on web")
    }

    func testMultilingualPaperTextWrapsAndReachesTheLastWordInPrint()throws {
        let page=try makePage()
        let title=try XCTUnwrap(SectionBlock.paperText("Relevé",page:page.id,among:[]))
        XCTAssertEqual(title.paperFrame,CGRect(x:80,y:90,width:320,height:72))
        let line="قياس النهر ١٢٫٥ · Échantillon 12,5 m à l’est. "
        let words="StartRiver\n"+String(repeating:line,count:7)+"\nEndRiver"
        let label=try XCTUnwrap(SectionBlock.paperText(words,page:page.id,among:[title]))
        XCTAssertGreaterThan(label.paperFrame.height,72)
        XCTAssertFalse(label.needsPaperFit)
        XCTAssertFalse(label.paperFrame.intersects(title.paperFrame))
        XCTAssertTrue(CGRect(origin:.zero,size:InkPage.size).contains(label.paperFrame))
        XCTAssertEqual(Array(label.bodyText.utf8),Array(words.utf8))
        let saved=try JSONDecoder().decode(SectionBlock.self,from:JSONEncoder().encode(label))
        XCTAssertEqual(saved,label)
        let paper=PaperExport(pages:[page],sections:[title,saved],printPaper:.a4)
        let pdf=try XCTUnwrap(PDFDocument(data:paper.document()))
        let printed=try XCTUnwrap(pdf.string)
        XCTAssertTrue(printed.contains("StartRiver"))
        XCTAssertTrue(printed.contains("EndRiver"))
        XCTAssertTrue(printed.unicodeScalars.contains{(0x600...0x6ff).contains($0.value)})
        let box=try XCTUnwrap(pdf.page(at:0)).bounds(for:.mediaBox)
        let end=try XCTUnwrap(pdf.findString("EndRiver",withOptions:[]).first)
        let bounds=end.bounds(for:try XCTUnwrap(pdf.page(at:0)))
        XCTAssertFalse(bounds.isEmpty)
        XCTAssertTrue(box.contains(bounds))
        let copy=try EditableSheets.open(EditableSheets(from:paper).bytes())
        XCTAssertFalse(copy.omittedFromPreview)
        XCTAssertEqual(Array(copy.labels.last?.bodyText.utf8 ?? "".utf8),Array(words.utf8))
    }

    func testClippedRotatedLabelsNeedReviewBeforeSharingAndFitKeepsTheWords()throws {
        let page=try makePage()
        let line="Third sample · Rive ouest · نهر ٢٣"
        let label=try XCTUnwrap(SectionBlock.paperText(line,page:page.id,among:[]))
        let clipped=label.setting("x",.int(748)).setting("y",.int(1004))
            .setting("width",.int(20)).setting("height",.int(20)).setting("paperTurns",.int(1))
        XCTAssertTrue(clipped.needsPaperFit)
        var paper=PaperExport(pages:[page],sections:[clipped])
        XCTAssertThrowsError(try paper.document()) {guard case SheetFileError.label=$0 else {return XCTFail()}}
        XCTAssertThrowsError(try paper.png()) {guard case SheetFileError.label=$0 else {return XCTFail()}}
        XCTAssertThrowsError(try EditableSheets(from:paper)) {guard case SheetFileError.label=$0 else {return XCTFail()}}
        paper.overlays=false
        XCTAssertFalse(try XCTUnwrap(PDFDocument(data:paper.document())).string?.contains("Third")==true)
        XCTAssertTrue(try EditableSheets.open(EditableSheets(from:paper).bytes()).labels.isEmpty)
        let fixed=try XCTUnwrap(clipped.fittingPaperText())
        XCTAssertFalse(fixed.needsPaperFit)
        XCTAssertEqual(fixed.key,clipped.key)
        XCTAssertEqual(fixed.bodyText,line)
        XCTAssertEqual(fixed.paperTurns,1)
        XCTAssertTrue(CGRect(origin:.zero,size:InkPage.size).contains(fixed.paperFrame))
        let valid=PaperExport(pages:[page],sections:[fixed])
        XCTAssertNotNil(try PDFDocument(data:valid.document()))
        // A file from before the export check may still contain a short box.
        let bytes=try EditableSheets(from:valid).bytes()
        var json=try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        var pages=try XCTUnwrap(json["pages"] as? [[String:Any]])
        var labels=try XCTUnwrap(pages[0]["labels"] as? [[String:Any]])
        labels[0]["width"]=1
        pages[0]["labels"]=labels
        json["pages"]=pages
        let legacy=try EditableSheets.open(JSONSerialization.data(withJSONObject:json))
        XCTAssertTrue(legacy.omittedFromPreview)
        XCTAssertEqual(legacy.labels.first?.bodyText,line)
        XCTAssertFalse(try XCTUnwrap(PDFDocument(data:legacy.preview())).string?.contains("Third")==true)
        let tooLong=String(repeating:"x\n",count:120)
        XCTAssertNil(SectionBlock.paperText(tooLong,page:page.id,among:[]))
        XCTAssertNil(SectionBlock.paperText(String(repeating:"🧭",count:8001),page:page.id,among:[]))
    }

    func testPreviewOmitsRemovedAndUncheckedLayers() throws {
        let first=try makePage()
        var removed=first.duplicate()
        removed.removed=true
        let visible:SectionBlock=["id":.string(newID()),"kind":.string("sticker"),"page":.string(first.id),
            "text":.string("On paper"),"x":.int(96),"y":.int(116),"width":.int(172),"height":.int(96)]
        let hidden=visible.setting("page",.string(removed.id)).setting("text",.string("Private drawing"))
        var export=PaperExport(pages:[removed,first],sections:[hidden,visible,.block("text",text:"Private paragraph")])
        let pdf=try XCTUnwrap(PDFDocument(data:export.document()))
        XCTAssertEqual(pdf.pageCount,1)
        XCTAssertTrue(pdf.string?.contains("On paper")==true)
        XCTAssertFalse(pdf.string?.contains("Private")==true)
        let full=try export.png()
        XCTAssertEqual(UIImage(data:full)?.size,CGSize(width:1536,height:2048))
        export.overlays=false
        let silent=try XCTUnwrap(PDFDocument(data:export.document()))
        XCTAssertFalse(silent.string?.contains("On paper")==true)
        let guided=try export.png()
        XCTAssertNotEqual(guided,full)
        export.guides=false
        XCTAssertNotEqual(try export.png(),guided)
        let leaf=try XCTUnwrap(pdf.page(at:0))
        for width in [CGFloat(320),CGFloat(1200)] {
            XCTAssertGreaterThanOrEqual(leaf.thumbnail(of:CGSize(width:width,height:width*1.5),for:.mediaBox).size.width,width-1)
        }
        XCTAssertThrowsError(try PaperExport(pages:[removed]).png())
        XCTAssertThrowsError(try PaperExport(pages:[first,first.duplicate()]).png())
    }

    func testEditableSheetsCarryOnlyReviewedContentAndKeepTheOriginalIndependent()throws {
        var original=try makePage()
        original.paper = .grid;original.label="Private title"
        var removed=InkPage()
        removed.removed=true
        let sticker:SectionBlock=["id":.string(newID()),"kind":.string("sticker"),"page":.string(original.id),
            "text":.string("River 12"),"x":.int(72),"y":.int(84),"width":.int(132),"height":.int(46),
            "paperSize":.int(23),"paperTurns":.int(2),"source":.string("Private attribution")]
        let hidden=sticker.setting("page",.string(removed.id)).setting("text",.string("Removed label"))
        let photo:SectionBlock=["id":.string(newID()),"kind":.string("attachment"),"file":.string(newID()),
            "name":.string("Secret photo"),"page":.string(original.id),"mime":.string("image/png")]
        let archive=try EditableSheets(from:PaperExport(pages:[original,removed],sections:[
            .block("text",text:"Other entry"),sticker,hidden,photo])).bytes()
        let body=String(decoding:archive,as:UTF8.self)
        for secret in ["Private title","Private attribution","Other entry","Secret photo","Removed label",
                       original.id,original.stamp,removed.id,sticker.key,"preview","account"] {
            XCTAssertFalse(body.contains(secret))
        }
        let data=try EditableSheets.open(archive)
        XCTAssertEqual(data.pages.count,1)
        XCTAssertEqual(data.labels.count,1)
        XCTAssertEqual(data.pages[0].paper,.grid)
        XCTAssertEqual(data.labels[0].bodyText,"River 12")
        XCTAssertEqual(data.labels[0].paperTurns,2)
        XCTAssertEqual(data.labels[0].paperSize,23)
        XCTAssertNotEqual(data.pages[0].id,original.id)
        XCTAssertFalse(data.pages[0].preview.isEmpty)
        let unmarked=try EditableSheets(from:PaperExport(pages:[original],sections:[sticker],guides:false,overlays:false)).bytes()
        XCTAssertFalse(String(decoding:unmarked,as:UTF8.self).contains("River 12"))
        let plain=try EditableSheets.open(unmarked)
        XCTAssertEqual(plain.pages[0].paper,.blank)
        XCTAssertTrue(plain.labels.isEmpty)
        var book=Notebook()
        book.add(title:"Draft",text:"My notes")
        book.put(original)
        let next=try data.appending(to:book,at:.init(book))
        let page=try XCTUnwrap(next.activePage)
        XCTAssertEqual(next.pages.count,2)
        XCTAssertNotEqual(original.id,page.id)
        XCTAssertEqual(next.pages.first,original)
        XCTAssertEqual(next.text,"My notes")
        XCTAssertEqual(next.sections.labels(on:page.id).first?.bodyText,"River 12")
        XCTAssertTrue(next.sections.labels(on:original.id).isEmpty)
        XCTAssertEqual(try PKDrawing(data:page.drawing).strokes.count,1)
        let third=try data.appending(to:next,at:.init(next))
        XCTAssertEqual(Set(third.pages.map(\.id)).count,3)
        XCTAssertEqual(Set(third.sections.map(\.key)).count,third.sections.count)
    }

    func testInvalidInkFileChangedNoteAndWrongAccountCannotModifyTheDestination()throws {
        let original=try makePage()
        let archive=try EditableSheets(from:PaperExport(pages:[original])).bytes()
        let data=try EditableSheets.open(archive)
        var book=Notebook()
        book.add(text:"Pending")
        let before=RestoredSheets.Destination(book)
        book.edit(text:"Newer text")
        XCTAssertThrowsError(try data.appending(to:book,at:before))
        let changed=RestoredSheets.Destination(book)
        book.add(text:"Another note")
        XCTAssertThrowsError(try data.appending(to:book,at:changed))
        XCTAssertEqual(book.pages.count,0)
        XCTAssertEqual(book.text,"Another note")
        XCTAssertThrowsError(try EditableSheets.open(Data(archive.dropLast())))
        XCTAssertThrowsError(try EditableSheets.open(Data(repeating:1,count:EditableSheets.limit+1)))
        var file=try XCTUnwrap(try JSONSerialization.jsonObject(with:archive) as? [String:Any])
        var items=try XCTUnwrap(file["pages"] as? [[String:Any]])
        items[0]["labels"]=[["text":"bad","x":Int.max,"y":40,"width":110,"height":140,"size":18,"turns":0] as [String:Any]]
        file["pages"]=items
        XCTAssertThrowsError(try EditableSheets.open(JSONSerialization.data(withJSONObject:file)))
        items[0]["labels"]=[];items[0]["drawing"]=Data("bad".utf8).base64EncodedString()
        file["pages"]=items
        XCTAssertThrowsError(try EditableSheets.open(JSONSerialization.data(withJSONObject:file)))
        XCTAssertEqual(book.pages.count,0)
    }

    @MainActor func testEditableSheetFileSurvivesStorageAndLeavesAnEarlierQueuedEditAlone()throws {
        let folder=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:folder)}
        let files=DeviceStore(directory:folder)
        try files.remember(.local)
        let desk=Desk(files:files)
        desk.edit(text:"My guest note")
        let page=try makePage()
        let path=folder.appending(path:"Notebook.carryink")
        try EditableSheets(from:PaperExport(pages:[page])).bytes().write(to:path)
        let received=try EditableSheets.read(path)
        try desk.addSheets(received,at:.init(desk.book))
        let reopened=try files.read(nil)
        XCTAssertEqual(reopened.text,"My guest note")
        XCTAssertTrue(desk.writing)
        XCTAssertEqual(reopened.visiblePages.first?.drawing,page.drawing)
        let current=folder.appending(path:"local.json"),backup=folder.appending(path:"untouched.json")
        let durable=try Data(contentsOf:current)
        try FileManager.default.moveItem(at:current,to:backup)
        try FileManager.default.createDirectory(at:current,withIntermediateDirectories:false)
        XCTAssertThrowsError(try desk.addSheets(received,at:.init(desk.book))) { error in
            XCTAssertEqual(error as? SheetFileError,.storage)
        }
        XCTAssertEqual(desk.book.pages,reopened.pages)
        XCTAssertEqual(desk.book.local?.write,reopened.local?.write)
        try FileManager.default.removeItem(at:current)
        try FileManager.default.moveItem(at:backup,to:current)
        XCTAssertEqual(try Data(contentsOf:current),durable)
        XCTAssertEqual(try files.read(nil).pages,reopened.pages)
        let owner=newID(),device=newID()
        let account=Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"r1",
                            devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        var book=Notebook(account:account)
        book.add(text:"Waiting for a receipt")
        let sent=try XCTUnwrap(book.queue())
        let target=RestoredSheets.Destination(book)
        let next=try received.appending(to:book,at:target)
        XCTAssertEqual(next.local?.pending,sent)
        XCTAssertNil(next.local?.pending?.pages)
        XCTAssertEqual(next.visiblePages.count,1)
        book.account?.library=ProjectLibrary(closed:[ClosedItem(space:sent.space,title:"Closed",state:"archived",at:2,count:1)],activity:[])
        XCTAssertFalse(RestoredSheets.Destination(book).available)
        XCTAssertThrowsError(try received.appending(to:book,at:target))
        XCTAssertThrowsError(try received.appending(to:book,at:.init(book)))
        XCTAssertEqual(book.local?.pending,sent)
        book.account=Account(version:1,owner:newID(),name:"Another reader",device:device,identity:"development",cursor:"r1",
                             devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        XCTAssertThrowsError(try received.appending(to:book,at:target))
    }

    func testPhysicalPDFSizesKeepTheWholePageAtTwoZoomLevels()throws {
        let first=try makePage()
        for paper in PrintPaper.allCases {
            let data=try PaperExport(pages:[first],printPaper:paper).document()
            let pdf=try XCTUnwrap(PDFDocument(data:data))
            let page=try XCTUnwrap(pdf.page(at:0))
            let bounds=page.bounds(for:.mediaBox)
            XCTAssertEqual(bounds.width,paper.size.width,accuracy:0.6)
            XCTAssertEqual(bounds.height,paper.size.height,accuracy:0.6)
            let placed=CGRect(origin:.zero,size:InkPage.size).applying(paper.placement)
            XCTAssertLessThanOrEqual(placed.maxX,paper.size.width+0.1)
            XCTAssertLessThanOrEqual(placed.maxY,paper.size.height+0.1)
            XCTAssertEqual(placed.width/placed.height,0.75,accuracy:0.0001)
            for zoom in [0.5,2.0] {
                let image=page.thumbnail(of:CGSize(width:bounds.width*zoom,height:bounds.height*zoom),for:.mediaBox)
                XCTAssertGreaterThanOrEqual(image.size.width,bounds.width*zoom-2)
            }
        }
    }

    func testPaperExportKeepsOriginalAndOmitsRemovedSheets() throws {
        let first = try makePage()
        var removed = first.duplicate()
        removed.removed = true
        removed.drawing = Data()
        var next = first.duplicate()
        next.paper = .dots
        let data = try PaperExport(pages:[first,removed,next]).document()
        let document = try XCTUnwrap(PDFDocument(data:data))
        XCTAssertEqual(document.pageCount,2)
        for index in 0..<document.pageCount {
            let page = try XCTUnwrap(document.page(at:index))
            XCTAssertEqual(page.bounds(for:.mediaBox).size,InkPage.size)
            XCTAssertTrue(page.thumbnail(of:CGSize(width:192,height:256),for:.mediaBox).size.width > 0)
        }
        XCTAssertEqual(try PKDrawing(data:first.drawing).strokes.count,1)
        XCTAssertThrowsError(try PaperExport(pages:[removed]).document())
    }
}
