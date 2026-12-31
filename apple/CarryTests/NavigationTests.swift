import XCTest
@testable import Carry

final class NavigationTests:XCTestCase {
    let owner=newID(),device=newID(),one=newID(),two=newID(),a=newID(),b=newID()
    private func workspace(_ other:String?=nil,deleted:Bool=false,moved:Bool=false) ->Account {
        let notes=[
            Note(id:a,space:moved ? two:one,title:"North",blocks:[.block("text",text:"Water 12")],revision:1,updatedAt:1,updatedBy:"Web",device:device),
            Note(id:b,space:two,title:"South",blocks:[.block("text",text:"Water 14")],revision:1,updatedAt:2,updatedBy:"Web",device:device)
        ]
        return Account(version:1,owner:other ?? owner,name:"Sample",device:device,identity:"development",cursor:"p1",devices:[],
            spaces:[Space(id:one,title:"Field"),Space(id:two,title:"Field")],notes:deleted ? [notes[1]]:notes,
            reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
    }

    func testIndependentWindowStoresAndSharedAccess() throws {
        let root=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let primary=DeviceStore(directory:root)
        let key=UUID()
        let secondary=primary.atWindow(key)
        let session=Session(owner:owner,origin:"https://window.invalid",token:"invented")
        let unrelated=Session(owner:newID(),origin:session.origin,token:"other")
        var left=Notebook(account:workspace(),selected:a)
        left.edit(text:"Left draft")
        left.selections[a]=Selection(start:3,length:1)
        var right=left.separateWindow()
        XCTAssertEqual(right.text,"Water 12")
        XCTAssertNil(right.local)
        right.edit(text:"Right draft")
        right.selections[a]=Selection(start:0,length:4)
        try primary.write(left,session:session)
        try secondary.write(right,session:session)
        try primary.remember(.account)
        try secondary.pendingRoute(CarryRoute(owner:owner,space:one,kind:.note,id:a))
        XCTAssertNil(try primary.pendingRoute())
        XCTAssertEqual(try secondary.pendingRoute()?.id,a)
        XCTAssertEqual(try secondary.entry(),.account)
        XCTAssertEqual(try primary.otherWindows(session),[WindowSlot(id:key)])
        XCTAssertEqual(try secondary.otherWindows(session),[WindowSlot(id:nil)])
        XCTAssertTrue(try primary.otherWindows(unrelated).isEmpty)
        XCTAssertEqual(try secondary.read(unrelated).drafts.count,0)
        let restored=try primary.read(session)
        XCTAssertEqual(restored.text,"Left draft")
        XCTAssertEqual(restored.selection,left.selection)
        XCTAssertNotEqual(restored.local?.write.operation,right.local?.write.operation)
        XCTAssertEqual(try secondary.read(session).text,"Right draft")
        XCTAssertEqual(try secondary.read(session).selection,right.selection)
        try secondary.remember(.locked)
        XCTAssertEqual(try primary.entry(),.locked)
        XCTAssertThrowsError(try primary.write(right,session:unrelated))
    }

    func testFollowOnlyMatchingWordsInTheSameAuthorizedParagraph() throws {
        var account=workspace()
        account.offlineUntil=Date().addingTimeInterval(3600).alertMS
        var left=Notebook(account:account,selected:a)
        var right=left
        let chosen="🌊 blue"
        left.edit(text:"The "+chosen+" bank.")
        right.edit(text:"Near the "+chosen+" bank.")
        right.selections[a]=Selection(start:9,length:chosen.utf16.count)
        let from=try XCTUnwrap(WindowPassage(right))
        XCTAssertEqual(from.selectedText,chosen)
        XCTAssertEqual(WindowPassage(left)?.matchingSelection(from:from),Selection(start:4,length:chosen.utf16.count))
        left.edit(text:"The "+chosen+" and "+chosen)
        XCTAssertNil(WindowPassage(left)?.matchingSelection(from:from))
        left.edit(text:"The blue bank.")
        XCTAssertNil(WindowPassage(left)?.matchingSelection(from:from))
        left.edit(text:right.text)
        XCTAssertEqual(WindowPassage(left)?.matchingSelection(from:from),right.selection)
        right.selections[a]=Selection(start:10,length:1)
        XCTAssertNil(WindowPassage(right)?.selectedText)
        right.selections[a]=Selection(start:9,length:Int.max)
        XCTAssertNil(WindowPassage(right)?.selectedText)
        XCTAssertNil(WindowPassage(left,at:Date().addingTimeInterval(7200)))
        var elsewhere=Notebook(account:account,selected:b)
        elsewhere.edit(text:right.text)
        XCTAssertFalse(try XCTUnwrap(WindowPassage(elsewhere)).belongs(to:from))
        var changed=workspace()
        changed.offlineUntil=account.offlineUntil
        XCTAssertFalse(try XCTUnwrap(WindowPassage(Notebook(account:changed,selected:a))).belongs(to:from))
        left.account=workspace(newID())
        XCTAssertNil(WindowPassage(left))
    }

    private struct WindowVault:SessionVault {
        let value:Session
        func session()throws ->Session? {value}
        func replace(with session:Session?)throws {XCTFail("No change to the device session is expected")}
    }

    @MainActor func testMyNotesOpensAllDraftsBeforeRestoringPaperOrDocument() throws {
        let root=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let files=DeviceStore(directory:root)
        try files.remember(.local)
        var guest=Notebook()
        guest.add(title:"Walk",text:"Two bridges")
        let walk=try XCTUnwrap(guest.selected)
        guest.add(title:"Map")
        let map=try XCTUnwrap(guest.selected)
        let sheet=InkPage()
        guest.put(sheet)
        guest.setWriting(true)
        try files.write(guest,session:nil)

        let desk=Desk(files:files)
        XCTAssertTrue(desk.showLibrary)
        XCTAssertEqual(desk.landing,.notes)
        XCTAssertEqual(desk.notesBrowser,NotesBrowser())
        let library=try NoteLibrary(desk.book)
        XCTAssertEqual(Set(library.results(desk.notesBrowser).map(\.id)),[walk,map])
        XCTAssertEqual(desk.book.selected,map)
        desk.openLibraryNote(map,from:library)
        XCTAssertFalse(desk.showLibrary)
        XCTAssertTrue(desk.writing)
        XCTAssertEqual(desk.book.visiblePages.first?.id,sheet.id)
        desk.browseNotes()
        XCTAssertTrue(desk.showLibrary)
        XCTAssertEqual(try files.read(nil).writing?[map],true)
        desk.openLibraryNote(walk,from:try NoteLibrary(desk.book))
        XCTAssertFalse(desk.showLibrary)
        XCTAssertEqual(desk.book.text,"Two bridges")
        desk.setDocument(true)
        desk.notesBrowser.query="Walk"
        desk.notesBrowser.filter = .drafts
        desk.restore()
        XCTAssertTrue(desk.showLibrary)
        XCTAssertEqual(desk.notesBrowser,NotesBrowser())
        XCTAssertEqual(desk.book.openDocument,walk)
        desk.openLibraryNote(walk,from:try NoteLibrary(desk.book))
        XCTAssertFalse(desk.showLibrary)
        XCTAssertTrue(desk.editingDocument)
        desk.browseNotes()
        desk.openLibraryNote(map,from:try NoteLibrary(desk.book))
        XCTAssertFalse(desk.editingDocument)
        XCTAssertTrue(desk.writing)
        XCTAssertEqual(try files.read(nil).drafts.map(\.write),guest.drafts.map(\.write))
    }

    @MainActor func testMyNotesOpensEveryProjectButKeepsAnExplicitSecondWindow() throws {
        let root=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let main=DeviceStore(directory:root),extra=main.atWindow(UUID())
        let session=Session(owner:owner,origin:Service.defaultOrigin,token:"invented")
        let vault=WindowVault(value:session)
        try main.remember(.account)
        var account=workspace()
        account.offlineUntil=Date().addingTimeInterval(3600).alertMS
        var primary=Notebook(account:account,selected:a)
        primary.edit(text:"Water 15")
        let secondary=Notebook(account:account,selected:b)
        try main.write(primary,session:session)
        try extra.write(secondary,session:session)
        let desk=Desk(files:main,vault:vault)
        XCTAssertTrue(desk.showLibrary)
        XCTAssertEqual(desk.notesBrowser,NotesBrowser())
        XCTAssertEqual(Set(try NoteLibrary(desk.book).results(desk.notesBrowser).map(\.id)),[a,b])
        XCTAssertEqual(try main.read(session).text,"Water 15")
        let other=Desk(files:extra,vault:vault)
        XCTAssertFalse(other.showLibrary)
        XCTAssertEqual(other.book.selected,b)
        desk.openLibraryNote(b,from:try NoteLibrary(desk.book))
        XCTAssertFalse(desk.showLibrary)
        XCTAssertEqual(desk.book.text,"Water 14")
        desk.browseNotes(in:account.spaces[1])
        desk.notesBrowser.query="South"
        desk.browseNotes()
        XCTAssertTrue(desk.showLibrary)
        XCTAssertEqual(desk.notesBrowser,NotesBrowser())
        XCTAssertEqual(Set(try NoteLibrary(desk.book).results(desk.notesBrowser).map(\.id)),[a,b])
        XCTAssertEqual(try main.read(session).draft(a)?.write.text,"Water 15")
    }

    @MainActor func testCompareAClosedWindowRejectsStaleDataAndLeavesBothDraftsAlone() throws {
        let root=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let main=DeviceStore(directory:root),extra=main.atWindow(UUID())
        let session=Session(owner:owner,origin:Service.defaultOrigin,token:"invented")
        try main.remember(.account)
        var account=workspace()
        account.offlineUntil=Date().addingTimeInterval(3600).alertMS
        var left=Notebook(account:account,selected:a),right=left
        left.edit(text:"The river flows.")
        right.edit(text:"A river rises.")
        left.selections[a]=Selection(start:0,length:3)
        right.selections[a]=Selection(start:2,length:5)
        let sent=try XCTUnwrap(left.queue())
        try main.write(left,session:session)
        try extra.write(right,session:session)
        let desk=Desk(files:main,vault:WindowVault(value:session))
        desk.panel = .windowDrafts
        let pair=try XCTUnwrap(try desk.windowComparisons().first)
        XCTAssertTrue(pair.here.pending)
        XCTAssertEqual(pair.there.text,right.text)
        right.edit(text:"The river receded.")
        right.selections[a]=Selection(start:4,length:5)
        try extra.write(right,session:session)
        XCTAssertFalse(desk.followSelection(pair))
        XCTAssertEqual(desk.book.selection,left.selection)
        let fresh=try XCTUnwrap(try desk.windowComparisons().first)
        XCTAssertTrue(desk.followSelection(fresh))
        XCTAssertEqual(desk.book.selection,Selection(start:4,length:5))
        XCTAssertNil(desk.panel)
        XCTAssertEqual(try main.read(session).local?.pending,sent)
        XCTAssertEqual(try main.read(session).text,left.text)
        XCTAssertEqual(try extra.read(session).local?.write,right.local?.write)
        desk.panel = .windowDrafts
        try extra.remember(.locked)
        XCTAssertThrowsError(try desk.windowComparisons())
        XCTAssertFalse(desk.followSelection(fresh))
    }

    func testReadingPositionStaysInItsWindowAndOutOfPendingWrites() throws {
        let root=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let main=DeviceStore(directory:root),other=main.atWindow(UUID())
        let session=Session(owner:owner,origin:Service.defaultOrigin,token:"invented")
        var left=Notebook(account:workspace(),selected:a)
        left.edit(text:"At 🌊 river level")
        left.selections[a]=Selection(start:6,length:5)
        let pending=try XCTUnwrap(left.queue())
        let line=ReadingLine(offset:6,fraction:0.2,showsSelection:true)
        left.rememberLine(line)
        var right=left
        let second=ReadingLine(offset:0,fraction:0,showsSelection:false)
        right.rememberLine(second)
        try main.write(left,session:session)
        try other.write(right,session:session)
        var restored=try main.read(session)
        XCTAssertEqual(restored.readingLine,line)
        XCTAssertEqual(try other.read(session).readingLine,second)
        XCTAssertEqual(restored.local?.pending,pending)
        XCTAssertNil(restored.separateWindow().readingLine)
        XCTAssertFalse(ReadingLine(offset:4,fraction:0,showsSelection:false).valid(in:restored.text))
        XCTAssertFalse(ReadingLine(offset:Int.max,fraction:0,showsSelection:false).valid(in:restored.text))
        XCTAssertFalse(ReadingLine(offset:1,fraction:.infinity,showsSelection:true).valid(in:restored.text))
        restored.selections[a]=Selection()
        XCTAssertNil(restored.readingLine)
        restored=left
        restored.account=workspace(newID())
        XCTAssertNil(restored.readingLine)
        restored=left
        restored.edit(text:"At 🌊 basin level")
        XCTAssertNil(restored.readingLine)
        XCTAssertEqual(restored.local?.pending,pending)
        restored=left
        try restored.accept(workspace(moved:true))
        XCTAssertNil(restored.readingLine)
        XCTAssertNil(restored.readingPositions?[a])
    }

    @MainActor func testReadingLineSurvivesReflowAndColdEditorWhileCursorIsElsewhere() throws {
        let body=(0..<80).map{"Field \($0). Follow the stream past the bridge and down to the falls."}.joined(separator:"\n")
        let selection=Selection(start:body.utf16.count-5,length:5)
        func make(_ width:CGFloat,_ position:ReadingLine?)->ParagraphViewport {
            let v=ParagraphViewport(frame:CGRect(x:0,y:0,width:width,height:250))
            v.font = .systemFont(ofSize:18)
            v.textContainerInset = .zero
            v.textContainer.lineFragmentPadding=0
            v.load(body,selection:selection,at:position)
            v.layoutIfNeeded()
            return v
        }
        func check(_ view:ParagraphViewport,_ position:ReadingLine)throws {
            let point=try XCTUnwrap(view.position(from:view.beginningOfDocument,offset:position.offset))
            let rect=view.caretRect(for:point)
            XCTAssertEqual(rect.minY+rect.height*position.fraction,view.bounds.minY,accuracy:2,"Reflow width \(view.bounds.width)")
            XCTAssertEqual(view.selectedRange,selection.range(in:body))
            XCTAssertEqual(view.text,body)
        }
        let wide=make(695,nil)
        wide.contentOffset.y=786
        wide.layoutIfNeeded()
        wide.settle()
        let saved=try XCTUnwrap(wide.visibleLine)
        XCTAssertGreaterThan(saved.offset,300)
        XCTAssertFalse(saved.showsSelection)
        wide.frame.size=CGSize(width:245,height:164)
        wide.layoutIfNeeded()
        try check(wide,saved)
        wide.frame.size=CGSize(width:695,height:315)
        wide.layoutIfNeeded()
        try check(wide,saved)
        let cold=make(300,saved)
        try check(cold,saved)
        cold.frame.size.width=510
        cold.layoutIfNeeded()
        try check(cold,saved)
    }

    @MainActor func testReadingLineKeepsAVisibleSelectionReachableWhenTheEditorShrinks() throws {
        let body=String(repeating:"Inspect the sample and follow the river upstream. 🌱\n",count:75)
        let range=NSRange(location:body.utf16.count-15,length:7)
        let view=ParagraphViewport(frame:CGRect(x:0,y:0,width:648,height:350))
        view.font = .systemFont(ofSize:18)
        view.load(body,selection:Selection(start:range.location,length:range.length),at:nil)
        view.layoutIfNeeded()
        let cursor=try XCTUnwrap(view.selectedTextRange?.start)
        view.contentOffset.y=view.caretRect(for:cursor).minY-270
        view.layoutIfNeeded()
        view.settle()
        XCTAssertTrue(try XCTUnwrap(view.visibleLine).showsSelection)
        view.frame.size=CGSize(width:312,height:100)
        view.layoutIfNeeded()
        XCTAssertTrue(view.bounds.intersects(view.caretRect(for:cursor)))
        XCTAssertEqual(view.selectedRange,range)
    }

    func testReturnAfterProcessDeathUsesEachProjectsSelectionAndUnsentText() throws {
        var book=Notebook(account:workspace(),selected:a)
        book.edit(text:"River level 12")
        book.selections[a]=Selection(start:6,length:5)
        book.openDocument=a
        XCTAssertTrue(book.resume(space:two))
        XCTAssertEqual(book.selected,b)
        XCTAssertNil(book.openDocument)
        book.edit(text:"Heron at 14")
        book.selections[b]=Selection(start:9,length:2)
        book.rememberLocation()
        let data=try JSONEncoder().encode(book)
        var reloaded=try JSONDecoder().decode(Notebook.self,from:data)
        XCTAssertTrue(reloaded.resume(space:one))
        XCTAssertEqual(reloaded.selected,a)
        XCTAssertEqual(reloaded.openDocument,a)
        XCTAssertEqual(reloaded.text,"River level 12")
        XCTAssertEqual(reloaded.selection,Selection(start:6,length:5))
        XCTAssertTrue(reloaded.resume(space:two))
        XCTAssertNil(reloaded.openDocument)
        XCTAssertEqual(reloaded.text,"Heron at 14")
        XCTAssertEqual(reloaded.selection,Selection(start:9,length:2))
        XCTAssertEqual(try reloaded.pendingSaves(for:owner).count,0)
        XCTAssertFalse(reloaded.resume(space:newID()))
        XCTAssertEqual(reloaded.selected,b)
        try reloaded.accept(workspace(moved:true))
        XCTAssertNil(reloaded.projectLocations?[one])
        XCTAssertFalse(reloaded.resume(space:one))
        XCTAssertEqual(reloaded.draft(a)?.write.text,"River level 12")
    }

    func testLinksRequireMatchingAccountSpaceAndTargetAndRejectCallback() throws {
        let route=try XCTUnwrap(CarryRoute(owner:owner,space:one,kind:.note,id:a))
        let url=try XCTUnwrap(route.url(scheme:"carrynotes-dev"))
        XCTAssertEqual(CarryRoute(url,scheme:"carrynotes-dev"),route)
        XCTAssertTrue(route.allows(workspace()))
        XCTAssertFalse(route.allows(workspace(newID())))
        XCTAssertFalse(route.allows(workspace(deleted:true)))
        XCTAssertFalse(route.allows(workspace(moved:true)))
        XCTAssertFalse(url.absoluteString.contains("North"))
        for value in [url.absoluteString+"?title=North",url.absoluteString+"/bad",url.absoluteString+"#North",
                       "carrynotes-dev://signin","carrynotes-dev://open/../note/false"] {
            XCTAssertNil(CarryRoute(try XCTUnwrap(URL(string:value)),scheme:"carrynotes-dev"))
        }
        XCTAssertNil(CarryRoute(url,scheme:"other"))
        XCTAssertNil(CarryRoute(owner:owner,space:one,kind:.comment,id:a))
        let thread=try XCTUnwrap(CarryRoute(owner:owner,space:one,kind:.comment,id:a,comment:newID()))
        let root=FileManager.default.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        try DeviceStore(directory:root).pendingRoute(thread)
        let restored=DeviceStore(directory:root)
        XCTAssertEqual(try restored.pendingRoute(),thread)
        try restored.pendingRoute(nil)
        XCTAssertNil(try restored.pendingRoute())
    }

    func testLocalCaptureIsolationReopenQueueDiscardAndDamage() throws {
        let root=FileManager.default.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let user=Session(owner:owner,origin:"https://example.test",token:newID())
        let other=Session(owner:newID(),origin:user.origin,token:newID())
        let data=Data("Saved on the phone.".utf8)
        let input=PickedSource(name:"field.txt",bytes:data)
        let inbox=DeviceInbox(session:user,root:root)
        let saved=try inbox.keep(input,origin:"picked")
        XCTAssertEqual(try inbox.keep(input,origin:"picked"),saved)
        XCTAssertTrue(try DeviceInbox(session:nil,root:root).drafts().isEmpty)
        XCTAssertTrue(try DeviceInbox(session:other,root:root).drafts().isEmpty)
        let reloaded=DeviceInbox(session:user,root:root)
        XCTAssertEqual(try reloaded.drafts(),[saved])
        XCTAssertEqual(try reloaded.read(saved),data)
        XCTAssertThrowsError(try DeviceInbox(session:other,root:root).read(saved))
        XCTAssertThrowsError(try reloaded.queued(saved,account:workspace(other.owner),space:one))
        XCTAssertThrowsError(try reloaded.queued(saved,account:workspace(),space:newID()))
        let item=try reloaded.queued(saved,account:workspace(),space:two)
        XCTAssertEqual(item.id,saved.id)
        XCTAssertEqual(item.call.operation,try inbox.queued(saved,account:workspace(),space:two).call.operation)
        XCTAssertEqual(item.call.command?.body?.original?.data,data)
        XCTAssertEqual(item.call.command?.space,two)
        XCTAssertTrue(item.valid(for:owner))
        try Data("altered".utf8).write(to:inbox.folder.appending(path:saved.id+".data"))
        XCTAssertThrowsError(try reloaded.read(saved))
        XCTAssertThrowsError(try inbox.queued(saved,account:workspace(),space:one))
        try reloaded.discard(saved)
        XCTAssertEqual(try reloaded.drafts(),[])
        XCTAssertFalse(inbox.owns(DeviceInbox(session:other,root:root).folder.appending(path:newID()+".m4a")))
    }
}
