import XCTest
import PDFKit
import PencilKit
import AVFAudio
@testable import Carry

final class StudyTests:XCTestCase {
    private let first="North bend",second="South bend"
    func make(_ titles:[String],rotation:Int=0,crop:Bool=false) throws ->StudyDocument {
        let rect=CGRect(x:0,y:0,width:450,height:560)
        let raw=UIGraphicsPDFRenderer(bounds:rect).pdfData{renderer in
            for title in titles {
                renderer.beginPage()
                (title as NSString).draw(at:CGPoint(x:78,y:100),withAttributes:[.font:UIFont.systemFont(ofSize:23)])
                UIColor.black.setFill();UIRectFill(CGRect(x:110,y:260,width:120,height:80))
            }
        }
        let pdf=try XCTUnwrap(PDFDocument(data:raw))
        if let page=pdf.page(at:0) {
            if crop {page.setBounds(CGRect(x:23,y:15,width:392,height:500),for:.cropBox)}
            page.rotation=rotation
        }
        let bytes=try XCTUnwrap(pdf.dataRepresentation())
        let item=DeviceInbox.Item(id:newID(),name:"Survey.pdf",origin:"picked",sha256:bytes.sha256,capturedAt:1,bytes:bytes.count)
        return try StudyDocument(data:bytes,source:StudySource(item,space:"guest"))
    }
    func stroke()->Data {
        let points=[CGPoint(x:120,y:80),CGPoint(x:245,y:160),CGPoint(x:340,y:200)]
        let samples=points.enumerated().map {i,point in
            PKStrokePoint(location:point,timeOffset:Double(i)*0.1,size:CGSize(width:6,height:6),opacity:1,force:0.7,azimuth:0,altitude:1)
        }
        let path=PKStrokePath(controlPoints:samples,creationDate:Date())
        return PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.blue),path:path)]).dataRepresentation()
    }

    func testDraggingAndKeyboardCitationUseTheSameSourceAndRejectOtherOwners() throws {
        let doc=try make([first,second])
        let leaf=try XCTUnwrap(doc.page(1))
        let area=try XCTUnwrap(leaf.matches(second).first?.region)
        var book=Notebook()
        book.add()
        let original=try XCTUnwrap(book.selected)
        let link=StudyCitation(note:original,source:doc.source,page:1,fingerprint:leaf.fingerprint,area:area)
        let drag=StudyDrag(owner:book.owner,paragraph:second,link:link)
        XCTAssertEqual(drag.target(in:book),link)
        XCTAssertEqual(drag.section.bodyText,second)
        book.add()
        let transferred=try JSONDecoder().decode(StudyDrag.self,from:JSONEncoder().encode(drag))
        let dropped=try XCTUnwrap(transferred.target(in:book))
        XCTAssertNotEqual(dropped.note,original)
        XCTAssertEqual(dropped.note,book.selected)
        XCTAssertEqual(dropped.source,link.source)
        XCTAssertEqual(dropped.page,1)
        XCTAssertEqual(dropped.fingerprint,leaf.fingerprint)
        XCTAssertEqual(dropped.area,area)
        XCTAssertNil(StudyDrag(owner:newID(),paragraph:second,link:link).target(in:book))
        let other=StudySource(try XCTUnwrap(doc.source.local),space:newID())
        let alien=StudyCitation(note:original,source:other,page:1,fingerprint:link.fingerprint,area:area)
        XCTAssertNil(StudyDrag(owner:book.owner,paragraph:second,link:alien).target(in:book))
    }

    func testPDFTextAndMarksKeepCropAndRotationThroughStorageAndExport() throws {
        for angle in [0,90,180,270] {
            let doc=try make([first,second],rotation:angle,crop:true)
            let original=doc.original
            let leaf=try XCTUnwrap(doc.page(0))
            XCTAssertEqual(leaf.rotation,angle)
            XCTAssertEqual(leaf.bounds.width,392,accuracy:0.2)
            let quote=try XCTUnwrap(leaf.matches(first).first)
            let text=try XCTUnwrap(leaf.quote(quote.region))
            XCTAssertTrue(text.text.contains(first))
            XCTAssertTrue(leaf.rect.contains(leaf.expand(quote.region)))
            var book=Notebook()
            book.add()
            var panel=StudyPane()
            panel.source=doc.source;panel.visible=true;panel.zoom=2;panel.x=0.71;panel.y=0.38
            book.changePane(panel)
            var mark=leaf.blank()
            mark.ink=stroke()
            mark.regions=[quote]
            mark.caption="Water at the bridge"
            book.changeMark(mark,on:doc.source,page:0)
            let reloaded=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
            XCTAssertEqual(reloaded.studyPane,panel)
            XCTAssertEqual(reloaded.study?.marks[doc.source.id]?[0],mark)
            XCTAssertEqual(try PKDrawing(data:mark.ink).strokes.count,1)
            XCTAssertNil(reloaded.drafts.first?.pending)
            let result=try doc.flattened([0:mark])
            let export=try XCTUnwrap(PDFDocument(data:result))
            XCTAssertEqual(export.pageCount,2)
            XCTAssertTrue(export.page(at:0)?.string?.contains("Water at the bridge")==true)
            XCTAssertEqual(doc.original,original)
            XCTAssertEqual(leaf.fingerprint,mark.fingerprint)
            XCTAssertNotEqual(result,original)
            let wrong=try make(["Elsewhere"])
            XCTAssertThrowsError(try wrong.flattened([0:mark]))
        }
    }
    func testOnlyUniqueUnchangedPageCanReceiveEarlierAnnotations() throws {
        let doc=try make([first,second])
        let wanted=try XCTUnwrap(doc.page(0)).fingerprint
        XCTAssertEqual(try make([second,first]).uniqueIndex(for:wanted),1)
        XCTAssertNil(try make([second]).uniqueIndex(for:wanted))
        XCTAssertNil(try make([first,second,first]).uniqueIndex(for:wanted))
        let other=Account(version:1,owner:newID(),name:"Alternate",device:newID(),identity:"development",cursor:"p2",devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        var book=Notebook(account:other)
        var value=StudyPane();value.source=doc.source
        book.changePane(value)
        XCTAssertNil(book.studyPane.source)
        XCTAssertThrowsError(try StudyDocument(data:Data("wrong".utf8),source:doc.source))
    }

    func testEarlierVersionIsIntactWhileCopyingToOneReorderedPage() throws {
        let file=newID(),space=newID()
        func version(_ names:[String]) throws -> StudyDocument {
            let contents=try make(names).original
            let info=FileInfo(file:file,space:space,name:"Original.pdf",revision:newID(),mime:"application/pdf",digest:contents.sha256,
                              provider:"local",kind:"pdf",searchable:"ok",bytes:contents.count,capturedAt:1,preview:false)
            return try StudyDocument(data:contents,source:StudySource(info))
        }
        let a=try version([first,second]),b=try version(["Title",second,first])
        let left=try XCTUnwrap(a.page(0)),right=try XCTUnwrap(a.page(1))
        var record=left.blank()
        record.ink=stroke()
        let original=record.ink
        let moved=try StudyRevision(earlier:a,updated:b,marks:[0:record,1:right.blank()],existing:[:])
        XCTAssertEqual(moved.proposed,[0:2,1:1])
        let result=try moved.copy(moved.proposed)
        XCTAssertEqual(result[2]?.fingerprint,left.fingerprint)
        XCTAssertEqual(try PKDrawing(data:XCTUnwrap(result[2]?.ink)).strokes.count,1)
        XCTAssertEqual(moved.marks[0]?.ink,original)
        XCTAssertThrowsError(try moved.copy([0:1,1:1]))
        let repeatPage=try version([first,first])
        let unresolved=try StudyRevision(earlier:a,updated:repeatPage,marks:[0:record],existing:[:])
        XCTAssertTrue(unresolved.proposed.isEmpty)
        XCTAssertTrue(try unresolved.copy([:]).isEmpty)
        XCTAssertEqual(try unresolved.copy([0:1]).count,1)
        let protected=try StudyRevision(earlier:a,updated:b,marks:[0:record],existing:result)
        XCTAssertThrowsError(try protected.copy([0:2]))
    }

    func testUnfiledRecordingResumesLocallyWithoutSendingIt() throws {
        let root=FileManager.default.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let inbox=DeviceInbox(session:nil,root:root)
        try inbox.prepare()
        let url=inbox.folder.appending(path:newID()+".m4a")
        // Silence exercises the real media container without asking for microphone access.
        do {
            let file=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey:44100,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:64000])
            let data=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:22050))
            data.frameLength=22050
            data.floatChannelData?[0].initialize(repeating:0,count:22050)
            try file.write(from:data)
        }
        let restored=DeviceInbox(session:nil,root:root)
        let record=try XCTUnwrap(restored.recordings().first)
        XCTAssertTrue(restored.owns(record))
        let saved=try restored.keepRecording(record)
        let player=try AVAudioPlayer(data:restored.read(saved))
        XCTAssertEqual(player.duration,0.5,accuracy:0.08)
        XCTAssertTrue(try restored.recordings().isEmpty)
        XCTAssertEqual(try inbox.drafts().first?.origin,"microphone")
        try restored.discard(saved)
        XCTAssertTrue(try inbox.drafts().isEmpty)
    }

    func projectQuote()throws ->(Notebook,StudyDrag,StudyDocument,FileInfo) {
        let original=try make([first,second],rotation:90,crop:true)
        let content=original.original
        let info=FileInfo(file:newID(),space:newID(),name:"Tidal chart.pdf",revision:"1",mime:"application/pdf",
                          digest:content.sha256,provider:"local",kind:"pdf",searchable:"ok",bytes:content.count,
                          capturedAt:1,preview:false)
        let owner=newID(),device=newID(),note=newID()
        let doc=try StudyDocument(data:content,source:StudySource(info))
        let page=try XCTUnwrap(doc.page(0))
        let match=try XCTUnwrap(page.matches(first).first)
        let entry=Note(id:note,space:info.space,title:"Chart",blocks:[.block("text",text:"A field day")],revision:1,
                       updatedAt:1,updatedBy:"iPad",device:device)
        let account=Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"x",
                            devices:[],spaces:[Space(id:info.space,title:"Harbor")],notes:[entry],reviews:[],
                            worker:Worker(status:"disabled",checkedAt:nil),library:ProjectLibrary(files:[info],closed:[],activity:[]),
                            offlineUntil:Date().addingTimeInterval(600).alertMS)
        let book=Notebook(account:account,selected:note)
        let link=StudyCitation(note:note,source:doc.source,page:0,fingerprint:page.fingerprint,area:match.region)
        return (book,StudyDrag(owner:owner,paragraph:first,link:link),doc,info)
    }

    func testCitedPDFRegionIsBoundToAnAttachmentOnTheOriginalPageNotTheMargin()throws {
        var (book,request,doc,_)=try projectQuote()
        let page=try XCTUnwrap(doc.page(0))
        var pane=StudyPane()
        pane.source=doc.source
        book.changePane(pane)
        var annotation=page.blank()
        annotation.caption="Private outline"
        annotation.ink=stroke()
        book.changeMark(annotation,on:doc.source,page:0)
        let offer=try XCTUnwrap(PDFCitation(request,in:book))
        XCTAssertTrue(offer.attaching)
        XCTAssertNil(book.local)
        let next=try XCTUnwrap(offer.applying(to:book))
        let write=try XCTUnwrap(next.local?.write)
        let raw=try JSONEncoder().encode(write)
        XCTAssertFalse(String(decoding:raw,as:UTF8.self).contains(annotation.caption))
        XCTAssertFalse(String(decoding:raw,as:UTF8.self).contains(annotation.ink.base64EncodedString()))
        XCTAssertEqual(next.study?.marks[doc.source.id]?[0],annotation)
        var peer=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(next))
        peer.study=nil
        let entry=try XCTUnwrap(peer.pdfCitation(for:offer.paragraph.key))
        XCTAssertEqual(entry.source,doc.source)
        XCTAssertEqual(entry.fingerprint,page.fingerprint)
        XCTAssertEqual(entry.area.midX,request.link.area.midX,accuracy:0.000001)
        XCTAssertEqual(entry.area.midY,request.link.area.midY,accuracy:0.000001)
        XCTAssertEqual(try entry.source.verify(doc.original),doc.original)
        let again=try XCTUnwrap(PDFCitation(request,in:peer))
        XCTAssertFalse(again.attaching)
        let linked=try XCTUnwrap(again.applying(to:peer))
        XCTAssertEqual(linked.sections.filter{$0.kind=="attachment"}.count,1)
        XCTAssertEqual(linked.pdfCitation(for:again.paragraph.key),entry)
        XCTAssertEqual(linked.pdfCitation(for:offer.paragraph.key),entry)
        let guest=linked.sections.copiedSections(pages:[:],guest:true)
        XCTAssertFalse(guest.contains{$0["pdfCitation"] != nil || $0["pdfCitations"] != nil})
    }

    func testPDFChoiceRejectsDeviceOnlySourcesChangedRevisionsExpiredAccessAndMissingFiles()throws {
        let (book,request,doc,info)=try projectQuote()
        let plan=try XCTUnwrap(PDFCitation(request,in:book))
        var next=try XCTUnwrap(plan.applying(to:book))
        let key=plan.paragraph.key
        var changed=book
        let fresh=try make(["New chart"])
        let update=FileInfo(file:info.file,space:info.space,name:"Later.pdf",revision:"2",mime:info.mime,
                            digest:fresh.original.sha256,provider:"local",kind:"pdf",searchable:"ok",
                            bytes:fresh.original.count,capturedAt:2,preview:false)
        changed.account?.library?.files=[update]
        XCTAssertNil(plan.applying(to:changed))
        next.account?.library?.files=[update]
        let prior=try XCTUnwrap(next.pdfCitation(for:key))
        XCTAssertEqual(prior.source.revision,info.revision)
        XCTAssertThrowsError(try prior.source.verify(fresh.original))
        XCTAssertEqual(try prior.source.verify(doc.original),doc.original)
        var expired=next
        expired.account?.offlineUntil=0
        XCTAssertNil(expired.pdfCitation(for:key))
        var hidden=next
        hidden.account?.library=ProjectLibrary(files:[info],closed:[
            ClosedItem(space:info.space,title:"Archived",state:"archived",note:request.link.note,at:1,count:1)
        ],activity:[])
        XCTAssertNil(hidden.pdfCitation(for:key))
        next.account?.library?.files=[]
        XCTAssertNil(next.pdfCitation(for:key))
        let local=StudyCitation(note:request.link.note,source:fresh.source,page:0,
                                fingerprint:request.link.fingerprint,area:request.link.area)
        var guest=Notebook()
        guest.add()
        let localDrag=StudyDrag(owner:guest.owner,paragraph:first,link:local)
        XCTAssertNotNil(localDrag.target(in:guest))
        XCTAssertNil(PDFCitation(localDrag,in:guest))
        XCTAssertNil(PDFCitation(StudyDrag(owner:newID(),paragraph:first,link:request.link),in:book))
    }

    func testMalformedOrAmbiguousPDFAreaCannotOpenAnotherSheet()throws {
        let (book,request,_,_)=try projectQuote()
        let plan=try XCTUnwrap(PDFCitation(request,in:book))
        let saved=try XCTUnwrap(plan.applying(to:book))
        let key=plan.paragraph.key
        let original=saved.sections
        let file=original[1],pointer=try XCTUnwrap(original.last?["pdfCitation"]?.string)
        let fields=try XCTUnwrap(file["pdfCitations"]?.object[pointer]?.object)
        for (name,value):(String,Carry.Value) in [("left",.int(-1)),("bottom",.int(Int.max)),
            ("right",.int(0)),("top",.number(0.2)),("revision",.string("2")),("page",.string("1")),
            ("fingerprint",.string("unknown")),("digest",.string("different"))] {
            var altered=saved
            var blocks=original
            blocks[1]=file.setting("pdfCitations",.object([pointer:.object(fields.setting(name,value))]))
            altered.updateSections(blocks,command:"edit")
            XCTAssertNil(altered.pdfCitation(for:key),name)
        }
        var removed=saved
        removed.updateSections(original.filter{$0.key != file.key},command:"delete")
        XCTAssertNil(removed.pdfCitation(for:key))
        var ambiguous=saved
        ambiguous.updateSections(original+[file.setting("id",.string(newID()))],command:"insert")
        XCTAssertNil(ambiguous.pdfCitation(for:key))
    }

    func testMarkedPreviewIncludesAllPagesOutsideTheOriginalAndNeverOverwritesTheSource() throws {
        var (book,_,doc,_)=try projectQuote()
        var pane=StudyPane()
        pane.source=doc.source
        pane.move(1)
        book.changePane(pane)
        let firstPage=try XCTUnwrap(doc.page(0)),secondPage=try XCTUnwrap(doc.page(1))
        var highlight=firstPage.blank()
        highlight.regions=[try XCTUnwrap(firstPage.matches(first).first)]
        book.changeMark(highlight,on:doc.source,page:0)
        var label=secondPage.blank()
        label.ink=stroke()
        label.caption="River label\nShoreline count\nFlood stage\nLate afternoon\nClose of survey\nLast observation"
        book.changeMark(label,on:doc.source,page:1)
        let inbox=DeviceInbox(session:nil)
        let clean=try XCTUnwrap(StudyExport(doc,marked:false,in:book))
        let marked=try XCTUnwrap(StudyExport(doc,marked:true,in:book))
        XCTAssertEqual(marked.page,1)
        XCTAssertEqual(marked.filename,"Marked Tidal chart.pdf")
        XCTAssertEqual(clean.filename,doc.source.name)
        let preview=try marked.prepare(in:inbox)
        let result=try XCTUnwrap(PDFDocument(data:preview))
        XCTAssertEqual(result.pageCount,2)
        XCTAssertNotEqual(doc.original,preview)
        let exported=try XCTUnwrap(result.page(at:1))
        XCTAssertGreaterThan(exported.bounds(for:.mediaBox).height,secondPage.rect.height)
        XCTAssertTrue(exported.string?.contains("Last observation")==true)
        let note=try XCTUnwrap(result.findString("River label",withOptions:[]).first)
        XCTAssertLessThan(note.bounds(for:exported).maxY,exported.bounds(for:.mediaBox).height-secondPage.rect.height)
        XCTAssertEqual(try clean.prepare(in:inbox),doc.original)
        XCTAssertFalse(doc.pdf.string?.contains("River label")==true)
        XCTAssertEqual(book.study?.marks[doc.source.id]?[1],label)
        XCTAssertThrowsError(try doc.flattened([2:label]))
        XCTAssertThrowsError(try doc.flattened([0:label]))
        XCTAssertTrue(marked.current(in:book))
        label.caption="An edit in a different window"
        book.changeMark(label,on:doc.source,page:1)
        XCTAssertFalse(marked.current(in:book))
        XCTAssertTrue(clean.current(in:book))
    }

    func testPreviewClosesOnChangedPDFRemovalAccountAndAccessExpiry() throws {
        var (book,_,doc,info)=try projectQuote()
        var pane=StudyPane()
        pane.source=doc.source
        book.changePane(pane)
        let plan=try XCTUnwrap(StudyExport(doc,marked:true,in:book))
        XCTAssertFalse(plan.current(in:book,at:Date().addingTimeInterval(601)))
        var removed=book
        removed.account?.library?.files=[]
        XCTAssertFalse(plan.current(in:removed))
        XCTAssertNil(StudyExport(doc,marked:false,in:removed))
        var next=book
        next.account?.library?.files=[FileInfo(file:info.file,space:info.space,name:info.name,revision:"v2",mime:info.mime,
            digest:"changed",provider:"local",kind:"pdf",searchable:"ok",bytes:info.bytes,capturedAt:2,preview:false)]
        XCTAssertFalse(plan.current(in:next))
        var changed=book
        changed.selected=newID()
        XCTAssertFalse(plan.current(in:changed))
        let other=Account(version:1,owner:newID(),name:"Another",device:newID(),identity:"development",cursor:"x",devices:[],
                          spaces:book.account?.spaces ?? [],notes:book.account?.notes ?? [],reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
                          library:book.account?.library,offlineUntil:book.account?.offlineUntil)
        changed=book
        changed.account=other
        XCTAssertFalse(plan.current(in:changed))
        book.account?.offlineUntil=0
        XCTAssertNil(StudyExport(doc,marked:false,in:book))
        XCTAssertFalse(plan.current(in:book))
    }

    func testEachWindowRestoresItsOwnReferenceControlsAndRevision()throws {
        var (book,_,doc,_)=try projectQuote()
        var pane=StudyPane()
        pane.source=doc.source
        pane.visible=true
        pane.leading=true
        pane.fraction=0.54
        pane.zoom=2.5;pane.x=0.7;pane.y=0.4
        pane.activeTool = .marker
        pane.showPages=true
        pane.showFind=true
        pane.inspectorOpen=true
        book.changePane(pane)
        let root=FileManager.default.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let primary=DeviceStore(directory:root),secondary=primary.atWindow(UUID())
        let session=Session(owner:book.owner,origin:"https://study.invalid",token:"invented")
        book.edit(text:"First window")
        let selected=try XCTUnwrap(book.selected)
        book.selections[selected]=Selection(start:6,length:6)
        var right=book.separateWindow()
        right.edit(text:"Independent")
        var adjacent=pane
        adjacent.inspectorOpen=false;adjacent.activeTool = .ink
        adjacent.showPages=false;adjacent.showFind=false
        adjacent.fraction=0.32;adjacent.leading=false
        right.changePane(adjacent)
        try primary.write(book,session:session)
        try secondary.write(right,session:session)
        let left=try primary.read(session),restored=try secondary.read(session)
        XCTAssertEqual(left.studyPane,pane)
        XCTAssertEqual(left.text,"First window")
        XCTAssertEqual(left.selection,Selection(start:6,length:6))
        XCTAssertEqual(restored.studyPane,adjacent)
        XCTAssertEqual(restored.text,"Independent")
        var changed=left.studyPane
        changed.source=try make(["Replacement"]).source
        XCTAssertEqual(changed.activeTool,.read)
        XCTAssertFalse(changed.showPages)
        XCTAssertFalse(changed.showFind)
        XCTAssertEqual(changed.fraction,0.54)
        let earlier=Data(#"{"visible":true,"leading":false,"fraction":0.42,"zoom":1.4,"page":0,"x":0.4,"y":0.6}"#.utf8)
        let legacy=try JSONDecoder().decode(StudyPane.self,from:earlier)
        XCTAssertEqual(legacy.activeTool,.read)
        XCTAssertFalse(legacy.inspectorOpen || legacy.showPages || legacy.showFind)
        XCTAssertEqual(legacy.zoom,1.4)
        let raw=try JSONEncoder().encode(try XCTUnwrap(left.local?.write))
        XCTAssertFalse(String(decoding:raw,as:UTF8.self).contains("Highlighter"))
    }

    func testInspectorDerivesDraftCitationsAndAttachmentsOnlyWhileAccessMatches()throws {
        let (book,request,_,_)=try projectQuote()
        let offer=try XCTUnwrap(PDFCitation(request,in:book))
        var draft=try XCTUnwrap(offer.applying(to:book))
        let content=try XCTUnwrap(InspectedNote(draft))
        XCTAssertEqual(content.citations.map(\.key),[offer.paragraph.key])
        XCTAssertEqual(content.attachments.first?.sourceReference?.file,offer.file.file)
        XCTAssertTrue(content.reviews.isEmpty)
        XCTAssertNil(InspectedNote(draft,now:Date().addingTimeInterval(900)))
        let closed=ClosedItem(space:content.scope,title:"Closed",state:"trash",note:content.note,at:1,count:1)
        let files=draft.account?.library?.files
        draft.account?.library=ProjectLibrary(files:files,closed:[closed],activity:[])
        XCTAssertNil(InspectedNote(draft))
        draft.account=nil
        XCTAssertNil(InspectedNote(draft))
        XCTAssertTrue(try XCTUnwrap(InspectedNote(book)).citations.isEmpty)
    }

    func testGuestOriginalPreviewNeedsTheVerifiedDeviceFileEvenAfterReview() throws {
        let root=FileManager.default.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let inbox=DeviceInbox(session:nil,root:root)
        let bytes=try make([first]).original
        let item=try inbox.keep(PickedSource(id:newID(),name:"Estuary.pdf",bytes:bytes),origin:"picked")
        let doc=try StudyDocument(data:bytes,source:StudySource(item,space:"guest"))
        var book=Notebook()
        book.add()
        var pane=StudyPane()
        pane.source=doc.source
        book.changePane(pane)
        let copy=try XCTUnwrap(StudyExport(doc,marked:false,in:book))
        XCTAssertEqual(try copy.prepare(in:inbox),bytes)
        XCTAssertNoThrow(try copy.checkLocalFile(inbox))
        let file=inbox.folder.appending(path:item.id+".data")
        try Data("Invalid replacement".utf8).write(to:file)
        XCTAssertThrowsError(try copy.checkLocalFile(inbox))
        try FileManager.default.removeItem(at:file)
        XCTAssertThrowsError(try copy.prepare(in:inbox))
        XCTAssertEqual(doc.original,bytes)
    }
}
