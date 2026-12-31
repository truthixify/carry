import XCTest
import UIKit
@testable import Carry

final class DocumentTests:XCTestCase {
    private let block=SectionBlock.block("text",text:"Field survey")
    private let second=SectionBlock.block("text",text:"Counted 40 responses at noon.")
    private let owner=newID(),project=newID(),note=newID(),device=newID()
    private var question:SectionBlock {
        ["id":.string("question"),"kind":.string("annotation"),"block":.string(second.key),
         "revision":.int(1),"style":.string("question"),"text":.string("Was this voluntary?"),
         "start":.int(8),"end":.int(20),"excerpt":.string("40 responses")]
    }
    private var mixed:[SectionBlock] {
        [block,second,question,
         ["id":.string("unknown"),"kind":.string("preserved"),"nested":.list([.int(4),.bool(true),.null])],
         ["id":.string("chart"),"kind":.string("table"),"rows":.list([.strings(["Day","Total"]),.strings(["Mon","40"])])]]
    }
    func snapshot(_ sections:[SectionBlock],_ revision:Int=1) -> Account {
        let n=Note(id:note,space:project,title:"River",blocks:sections,revision:revision,updatedAt:1,updatedBy:"Web",device:newID())
        return Account(version:1,owner:owner,name:"Test",device:device,identity:"development",cursor:"scope.\(revision)",
                       devices:[],spaces:[Space(id:project,title:"Pond")],notes:[n],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
    }
    @MainActor func testTextAndInsertionPointPersistTogetherInBothEditors()throws {
        let folder=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:folder)}
        let files=DeviceStore(directory:folder)
        try files.remember(.local)
        let desk=Desk(files:files)
        let id=try XCTUnwrap(desk.book.selected)
        let input="👩🏽‍🔬 Ōṣun · 学校"
        let position=Selection(start:"👩🏽‍🔬 ".utf16.count,length:4)
        desk.edit(text:input,selection:position)
        let snapshot=try files.read(nil)
        XCTAssertEqual(snapshot.text,input)
        XCTAssertEqual(snapshot.selection,position)
        let extra=SectionBlock.block("text",text:"مدرسة")
        let updated=desk.book.sections+[extra]
        let cursor=SectionCursor(block:extra.key,selection:Selection(start:2,length:2))
        desk.documentChange(updated,command:"paste",cursor:cursor)
        let after=try files.read(nil)
        XCTAssertEqual(after.sections.last?.bodyText,"مدرسة")
        XCTAssertEqual(after.documentCursor?[id],cursor)
        XCTAssertEqual(after.local?.sectionSelection?[extra.key],cursor.selection)
        XCTAssertEqual(after.selection,position)
        XCTAssertNil(after.local?.pending)
    }

    func testRemotePlaceDoesNotMoveLocalCursorOrRevealDraft() throws {
        let first=snapshot(mixed)
        let range=Selection(start:0,length:4)
        let cursor=SectionCursor(block:block.key,selection:range)
        var book=Notebook(account:first,selected:note,openDocument:note,documentCursor:[note:cursor])
        book.edit(text:"Local survey only")
        let spot=SourceSpot(file:newID(),revision:"41",part:1,start:2,end:8)
        let point=PlacePosition(note:note,revision:1,block:second.key,start:8,end:20,source:spot,activity:"Reading",next:"Compare")
        let place=SavedPlace(id:newID(),space:project,device:"iPhone",project:"Pond",state:"ready",reason:"Ready",at:100,position:point)
        var data=first
        data.library=ProjectLibrary(checkpoints:[place],closed:[],activity:[])
        try book.accept(data)
        XCTAssertEqual(book.text,"Local survey only")
        XCTAssertEqual(book.documentCursor?[note],cursor)
        XCTAssertThrowsError(try book.openSection(note:note,revision:1,block:second.key,start:8,end:20))
        XCTAssertEqual(book.documentCursor?[note],cursor)
        var clean=Notebook(account:data)
        try clean.openSection(note:note,revision:1,block:second.key,start:8,end:20)
        let restored=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(clean))
        XCTAssertEqual(restored.account?.library?.checkpoints?.first?.position?.source,spot)
        XCTAssertEqual(restored.documentCursor?[note]?.selection,Selection(start:8,length:12))
        XCTAssertEqual(restored.documentCursor?[note]?.block,second.key)
        XCTAssertEqual(restored.openDocument,note)
        XCTAssertThrowsError(try clean.openSection(note:note,revision:2,block:second.key,start:8,end:20))
        let twin=Note(id:newID(),space:newID(),title:"River",blocks:mixed,revision:1,updatedAt:2,updatedBy:"Web",device:newID())
        let changed=Account(version:1,owner:owner,name:"Test",device:device,identity:"development",cursor:"2",
                            devices:[],spaces:[],notes:[twin],reviews:[],worker:first.worker)
        try clean.accept(changed)
        XCTAssertNil(clean.current)
        XCTAssertNil(clean.openDocument)
        XCTAssertNotEqual(clean.selected,twin.id)
    }
    func testCaptureRetryIsBoundToTheOriginalOwnerDeviceAndReceipt() throws {
        let a=snapshot(mixed)
        let item=QueuedClip(account:a,title:"Unfiled",origin:"typed",body:.init(kind:"text",text:"A private thought."),space:nil)
        var book=Notebook(account:a,localCaptures:[item])
        let encoded=try JSONEncoder().encode(book)
        book=try JSONDecoder().decode(Notebook.self,from:encoded)
        XCTAssertEqual(book.retryableClip?.call.operation,item.call.operation)
        XCTAssertNil(book.retryableClip?.call.command?.space)
        XCTAssertFalse(item.valid(for:newID()))
        XCTAssertFalse(CaptureBody(kind:"link",text:"",url:"file:///sample").supported)
        let renewed=Account(version:1,owner:owner,name:"Test",device:newID(),identity:"development",cursor:"1",
                            devices:[],spaces:[],notes:[],reviews:[],worker:a.worker)
        try book.accept(renewed)
        XCTAssertNil(book.retryableClip)
        let op=try XCTUnwrap(item.call.operation)
        var reply=Reply(data:renewed,receipt:Receipt(operation:op,note:nil,review:nil,revision:nil,clip:newID()))
        XCTAssertThrowsError(try book.acceptClip(item,reply:reply))
        XCTAssertEqual(book.clips.count,1)
        reply.receipt?.clip=item.id
        try book.acceptClip(item,reply:reply)
        XCTAssertTrue(book.clips.isEmpty)
    }
    func testReorderDetachAndUndoSurviveRestart() throws {
        var book=Notebook(account:snapshot(mixed),selected:note)
        var moved=mixed
        moved.swapAt(0,1)
        book.updateSections(moved,command:"move")
        XCTAssertEqual(book.local?.write.block,second.key)
        XCTAssertEqual(book.sections[2]["block"],.string(second.key))
        book.edit(text:"Counted 40")
        let disk=try JSONEncoder().encode(book)
        var reopened=try JSONDecoder().decode(Notebook.self,from:disk)
        XCTAssertEqual(reopened.sections[2]["excerpt"],.string("40 responses"))
        XCTAssertEqual(reopened.sections[2]["detached"],.bool(true))
        reopened.updateSections(try XCTUnwrap(reopened.local?.undo?.last),command:"undo")
        XCTAssertEqual(reopened.sections,moved)
        reopened.updateSections(try XCTUnwrap(reopened.local?.redo?.last),command:"redo")
        XCTAssertEqual(reopened.sections[2]["detached"],.bool(true))
        XCTAssertEqual(reopened.sections[3],mixed[3])
    }
    func testUnsentSecondEditAndParallelHeadingSurviveReceipt() throws {
        var book=Notebook(account:snapshot(mixed),selected:note)
        var first=mixed
        first[1]=second.replacing(second.bodyText+" West.")
        book.updateSections(first,command:"edit")
        let queued=try XCTUnwrap(book.queue())
        var later=first
        later[1]=second.replacing(second.bodyText+" West. More rain.")
        book.updateSections(later,command:"edit")
        XCTAssertEqual(book.local?.pending,queued)
        XCTAssertTrue(book.validDrafts)
        first[0]=block.replacing("An independent change")
        try book.accept(snapshot(first,3),receipt:Receipt(operation:queued.operation,note:note,review:nil,revision:3))
        let next=try XCTUnwrap(book.local?.write)
        XCTAssertEqual(next.text,"An independent change")
        XCTAssertEqual(next.blocks?[1],later[1])
        XCTAssertEqual(next.blocks?[3],mixed[3])
        XCTAssertEqual(next.base,3)
        XCTAssertNotEqual(next.operation,queued.operation)
        XCTAssertNil(book.local?.pending)
    }
    func testGuestRecoveryGetsFreshIdentitiesWithoutResurrectingTheRemovedProject() throws {
        var book=Notebook(account:snapshot(mixed),selected:note)
        book.updateSections(mixed+[SectionBlock.block("tag",text:"blue")],command:"insert")
        let old=try XCTUnwrap(book.local)
        let empty=Account(version:1,owner:owner,name:"Test",device:device,identity:"development",cursor:"new",
                          devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        try book.accept(empty)
        XCTAssertTrue(book.needsRecovery)
        book.recoverCopy()
        let copy=try XCTUnwrap(book.local?.write)
        XCTAssertNotEqual(copy.note,note)
        XCTAssertNotEqual(copy.space,project)
        XCTAssertNotEqual(copy.block,block.key)
        XCTAssertEqual(copy.base,0)
        XCTAssertEqual(copy.blocks?[2]["block"],copy.blocks?[1]["id"])
        XCTAssertEqual(book.draft(note)?.write,old.write)
        XCTAssertTrue(book.validDrafts)
    }
    func testSplitThroughCitationKeepsBothHalvesOfFormattingAndSupportsReattachment() throws {
        let marked=try XCTUnwrap(second.toggleMark("bold",NSRange(location:8,length:12)))
        let starting=[block,marked,question]
        let split=trackQuestions(starting,try XCTUnwrap(starting.splitSection(second.key,at:11)))
        XCTAssertEqual(split[3]["detached"],.bool(true))
        XCTAssertEqual(split[3]["excerpt"],question["excerpt"])
        XCTAssertEqual(split[1]["marks"]?.array.first?.object["end"],.int(11))
        XCTAssertEqual(split[2]["marks"]?.array.first?.object["start"],.int(0))
        let joined=try XCTUnwrap(split.joinedSection(split[2].key))
        XCTAssertEqual(joined[1].bodyText,second.bodyText)
        let anchored=try XCTUnwrap(joined[1].anchoring(joined[2],selection:Selection(start:8,length:12),revision:2))
        XCTAssertEqual(anchored["excerpt"],question["excerpt"])
        XCTAssertEqual(anchored["detached"],.bool(false))
        XCTAssertEqual(anchored["revision"],.int(2))
        XCTAssertNil([SectionBlock.block("text",text:"🎒")].first?.toggleMark("italic",NSRange(location:1,length:1)))
    }

    func testRemovedSheetObjectsStayOutOfTextAndGuestCopiesWithoutLosingTheOriginals() throws {
        var guest=Notebook()
        guest.add(title:"Tides",text:"River")
        var sheet=InkPage()
        let other=InkPage()
        guest.put(sheet)
        guest.put(other)
        let original=sheet.drawing
        let label=SectionBlock.block("sticker",text:"Hidden field label").setting("page",.string(sheet.id))
        let photo=SectionBlock.block("attachment",text:"").setting("page",.string(sheet.id)).setting("name",.string("Hidden map.png"))
        let active=SectionBlock.block("sticker",text:"Visible").setting("page",.string(other.id))
        guest.updateSections(guest.sections+[label,photo,second,active],command:"insert")
        XCTAssertTrue(guest.sharedText.contains("Hidden field label"))
        sheet.removed=true
        guest.put(sheet)
        let reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(guest))
        XCTAssertEqual(reopened.sharedText,"Tides\n\nRiver\n\n"+second.bodyText+"\n\nVisible")
        var target=Notebook(account:snapshot(mixed),selected:note)
        target.copyLocalNote(from:reopened)
        XCTAssertEqual(target.sections.count,3)
        XCTAssertEqual(target.sharedText,reopened.sharedText)
        XCTAssertEqual(target.visiblePages.count,1)
        XCTAssertEqual(target.sections.last?["page"]?.string,target.visiblePages.first?.id)
        let joined=try XCTUnwrap(reopened.sections.joinedSection(second.key,visible:reopened.visibleSections))
        XCTAssertEqual(joined[0].bodyText,"River"+second.bodyText)
        XCTAssertEqual(Array(joined[1...2]),[label,photo])
        var restored=reopened
        sheet.removed=false
        restored.put(sheet)
        XCTAssertTrue(restored.sharedText.contains("Hidden field label"))
        XCTAssertTrue(restored.sharedText.contains("Hidden map.png"))
        XCTAssertEqual(restored.pages.first{$0.id==sheet.id}?.drawing,original)
    }

    func testOfflineLabelsRememberOnlyLiveSheetsWhenTheOriginalDisappears() throws {
        let live=InkPage()
        var removed=InkPage()
        removed.removed=true
        let a=SectionBlock.block("sticker",text:"Rainfall").setting("page",.string(live.id))
        let b=SectionBlock.block("sticker",text:"Deleted observations").setting("page",.string(removed.id))
        let accepted=Note(id:note,space:project,title:"Field study",blocks:[block,a,b],revision:1,
                          updatedAt:1,updatedBy:"Web",device:device,pages:[live,removed])
        func data(_ notes:[Note]) -> Account {
            Account(version:1,owner:owner,name:"Test",device:device,identity:"development",cursor:newID(),
                    devices:[],spaces:notes.isEmpty ? []:[Space(id:project,title:"Pond")],notes:notes,reviews:[],
                    worker:Worker(status:"disabled",checkedAt:nil))
        }
        var book=Notebook(account:data([accepted]),selected:note)
        book.updateSections([block,a.setting("text",.string("Rainfall 40")),b],command:"edit")
        XCTAssertNil(book.local?.write.pages)
        let stored=try JSONEncoder().encode(book)
        book=try JSONDecoder().decode(Notebook.self,from:stored)
        try book.accept(data([]))
        XCTAssertTrue(book.needsRecovery)
        XCTAssertEqual(book.visibleSections.map(\.bodyText),[block.bodyText,"Rainfall 40"])
        book.recoverCopy()
        XCTAssertEqual(book.sections.map(\.bodyText),[block.bodyText,"Rainfall 40"])
        XCTAssertTrue(book.sections.allSatisfy{$0.kind=="text"})
        XCTAssertTrue(book.pages.isEmpty)
        XCTAssertEqual(book.draft(note)?.write.blocks?.count,3)
    }

    func testCopyingAGuestDocumentRetainsItsPaperAndAnchorsWithFreshIdentities() throws {
        var guest=Notebook()
        guest.add(title:"Field report",text:"Visit")
        let page=InkPage()
        guest.put(page)
        let label=SectionBlock.block("sticker",text:"North").setting("page",.string(page.id))
        guest.updateSections(guest.sections+[second,question,label],command:"insert")
        var book=Notebook(account:snapshot(mixed),selected:note)
        book.copyLocalNote(from:guest)
        XCTAssertEqual(book.sections.count,4)
        XCTAssertEqual(book.sections[2]["block"],book.sections[1]["id"])
        XCTAssertNotEqual(book.sections[1].key,second.key)
        XCTAssertNotEqual(book.activePage?.id,page.id)
        XCTAssertEqual(book.sections[3]["page"]?.string,book.activePage?.id)
        XCTAssertEqual(book.local?.write.owner,owner)
        XCTAssertEqual(book.local?.write.block,book.sections[0].key)
        XCTAssertNil(book.local?.undo)
        XCTAssertEqual(guest.sections[3]["page"]?.string,page.id)
    }

    func testPlainSaveThenDocumentEditRebasesOnAcceptedRemoteSection() throws {
        var book=Notebook(account:snapshot([block]),selected:note)
        book.edit(text:"Edited on phone")
        let sent=try XCTUnwrap(book.queue())
        XCTAssertNil(sent.blocks)
        book.updateSections(book.sections+[SectionBlock.block("tag",text:"Water")],command:"insert")
        try book.accept(snapshot([block.replacing(sent.text),second],3),
                        receipt:Receipt(operation:sent.operation,note:note,review:nil,revision:3))
        XCTAssertTrue(book.sections.contains(second))
        XCTAssertTrue(book.sections.contains{$0.bodyText=="Water"})
        XCTAssertEqual(book.local?.write.base,3)
        XCTAssertNil(book.local?.undo)
    }

    @MainActor func testFormattedPasteKeepsTextAndSafeInlineTraits() throws {
        let styled=NSAttributedString(string:"brief ",attributes:[.font:UIFont.boldSystemFont(ofSize:20)])
        let next=try XCTUnwrap(block.pasting(styled,at:NSRange(location:0,length:0)))
        XCTAssertEqual(next.bodyText,"brief Field survey")
        XCTAssertEqual(next["marks"]?.array.first?.object["style"],.string("bold"))
        let rendered=next.styledText()
        XCTAssertTrue((rendered.attribute(.font,at:1,effectiveRange:nil) as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitBold)==true)
        XCTAssertNil(block.pasting(NSAttributedString(string:"\u{fffc}"),at:NSRange(location:0,length:0)))
    }

    func testOptionalProjectFieldsAndCollidingNamesRemainScoped() throws {
        let raw=#"{"id":"a","title":"River","organization":{"pinned":true,"priority":"high","goal":"Census","tags":["heron"],"items":{},"folders":[],"tasks":[]}}"#
        let s=try JSONDecoder().decode(Space.self,from:Data(raw.utf8))
        let other=Space(id:project,title:"River")
        let account=snapshot(mixed)
        XCTAssertNotEqual(s.display(in:[s,other]),other.display(in:[s,other]))
        XCTAssertTrue(s.details.pinned)
        XCTAssertTrue(account.projectNotes(s,query:"responses").isEmpty)
        XCTAssertEqual(account.projectNotes(other,query:"responses").first?.id,note)
        XCTAssertEqual(account.projectNotes(other,query:"Total").first?.id,note)
        XCTAssertNil(try JSONDecoder().decode(Space.self,from:Data(#"{"id":"old","title":"Notes"}"#.utf8)).organization)
    }

    private func revisionSelection()throws ->(Notebook,Note) {
        var book=Notebook(account:snapshot(mixed,2),selected:note)
        book.account?.offlineUntil=Date().addingTimeInterval(600).alertMS
        book.openDocument=note
        var prior=mixed
        prior[1]=second.replacing("The tide rose at noon.")
        return (book,try XCTUnwrap(snapshot(prior).notes.first))
    }

    func testHistoryCanApplyOneParagraphWithoutOverwritingQueuedOrUnsentNeighbors()throws {
        var (book,prior)=try revisionSelection()
        var page=InkPage()
        page.preview=try page.portable()
        book.put(page)
        book.edit(text:"Pending fieldwork")
        let queued=try XCTUnwrap(book.queue())
        book.edit(text:"Unsent observations")
        book.documentCursor=[note:SectionCursor(block:block.key,selection:Selection(start:3,length:5))]
        let change=try XCTUnwrap(ParagraphChange.between(prior,and:book).first{$0.id==second.key})
        let edited=try XCTUnwrap(change.replacing(in:book,with:change.earlier.bodyText,from:prior))
        XCTAssertEqual(edited.current?.revision,2)
        XCTAssertEqual(edited.openDocument,note)
        XCTAssertEqual(edited.sections[0],book.sections[0])
        XCTAssertEqual(edited.sections[1].bodyText,"The tide rose at noon.")
        XCTAssertEqual(edited.sections[2]["excerpt"],.string("40 responses"))
        XCTAssertEqual(edited.sections[2]["detached"],.bool(true))
        XCTAssertEqual(edited.sections[3...],book.sections[3...])
        XCTAssertEqual(edited.visiblePages,book.visiblePages)
        XCTAssertEqual(edited.documentCursor,book.documentCursor)
        XCTAssertEqual(edited.local?.pending,queued)
        XCTAssertEqual(edited.local?.write.text,"Unsent observations")
        var reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(edited))
        XCTAssertEqual(reopened.local?.pending,queued)
        reopened.updateSections(try XCTUnwrap(reopened.local?.undo?.last),command:"undo")
        XCTAssertEqual(reopened.sections,book.sections)
        XCTAssertEqual(reopened.local?.pending,queued)
        reopened.updateSections(try XCTUnwrap(reopened.local?.redo?.last),command:"redo")
        XCTAssertEqual(reopened.sections,edited.sections)
    }

    func testHistoryCombinationTracksSurvivingFormattingQuestionsAndSelections()throws {
        var (book,prior)=try revisionSelection()
        var sections=mixed
        let range=NSRange(location:8,length:12)
        sections[1]=try XCTUnwrap(second.toggleMark("bold",range)).setting("future",.string("keep"))
        book.updateSections(sections,command:"format")
        let selected=Selection(start:range.location,length:range.length)
        book.documentCursor=[note:SectionCursor(block:second.key,selection:selected)]
        book.drafts[0].sectionSelection=[second.key:selected]
        let change=try XCTUnwrap(ParagraphChange.between(prior,and:book).first)
        let edited=try XCTUnwrap(change.replacing(in:book,with:"🪴 "+second.bodyText,from:prior))
        let expected=Selection(start:11,length:12)
        XCTAssertEqual(edited.sections[1]["future"],.string("keep"))
        XCTAssertEqual(edited.sections[1]["marks"]?.array.first?.object["start"],.int(11))
        XCTAssertEqual(edited.sections[2]["start"],.int(11))
        XCTAssertNotEqual(edited.sections[2]["detached"],.bool(true))
        XCTAssertEqual(edited.documentCursor?[note]?.selection,expected)
        XCTAssertEqual(edited.local?.sectionSelection?[second.key],expected)
        XCTAssertEqual(edited.sections[1].key,second.key)
        XCTAssertEqual(edited.local?.write.commands?.last,"edit")
    }

    func testHistoryChoiceCannotCrossRevisionProjectRemovedParagraphOrAccessDeadline()throws {
        var (book,prior)=try revisionSelection()
        let choice=try XCTUnwrap(ParagraphChange.between(prior,and:book).first)
        let text=choice.earlier.bodyText
        XCTAssertNil(choice.replacing(in:book,with:String(repeating:"A",count:100001),from:prior))
        XCTAssertNil(choice.replacing(in:book,with:second.bodyText,from:prior))
        let unrelated=Note(id:note,space:newID(),title:prior.title,blocks:prior.blocks,
                           revision:1,updatedAt:1,updatedBy:"iPad",device:device)
        XCTAssertNil(choice.replacing(in:book,with:text,from:unrelated))
        var expired=book
        expired.account?.offlineUntil=Date().addingTimeInterval(-2).alertMS
        var hidden=book
        hidden.account?.library=ProjectLibrary(closed:[ClosedItem(space:project,title:"Closed",state:"archived",note:note,at:3,count:1)],activity:[])
        var revised=book
        revised.account=snapshot(mixed,3)
        revised.account?.offlineUntil=book.account?.offlineUntil
        var missing=book
        missing.updateSections(mixed.filter{$0.key != second.key},command:"delete")
        var changed=book
        changed.updateSections(mixed.map{$0.key==second.key ? $0.replacing("Another edit"):$0},command:"edit")
        book.edit(text:"Neighbor")
        book.drafts[0].write.owner=newID()
        for snapshot in [expired,hidden,revised,missing,changed,book] {
            XCTAssertNil(choice.replacing(in:snapshot,with:text,from:prior))
        }
    }
}
