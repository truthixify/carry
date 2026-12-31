import XCTest
import PDFKit
import PencilKit
@testable import Carry

extension StudyTests {
    private func later(_ doc:StudyDocument,indices:[Int],turn:Int?=nil) throws ->(StudyDocument,FileInfo) {
        let arranged=PDFDocument()
        for index in indices {
            let page=try XCTUnwrap(doc.pdf.page(at:index)?.copy() as? PDFPage)
            if let turn {page.rotation=turn}
            arranged.insert(page,at:arranged.pageCount)
        }
        let data=try XCTUnwrap(arranged.dataRepresentation())
        let info=FileInfo(file:doc.source.file,space:doc.source.space,name:doc.source.name,revision:newID(),
                          mime:"application/pdf",digest:data.sha256,provider:"local",kind:"pdf",searchable:"ok",
                          bytes:data.count,capturedAt:2,preview:false)
        return (try StudyDocument(data:data,source:StudySource(info)),info)
    }

    private func prepareReview(_ indices:[Int],annotated:Bool=true) throws ->(Notebook,String,StudyRevision) {
        var (book,request,original,_)=try projectQuote()
        var pane=StudyPane()
        pane.visible=true
        pane.source=original.source
        book.changePane(pane)
        if annotated {
            let page=try XCTUnwrap(original.page(0))
            var mark=page.blank()
            mark.caption="Check rising tide"
            mark.regions=[try XCTUnwrap(page.matches("North").first)]
            mark.ink=stroke()
            book.changeMark(mark,on:original.source,page:0)
        }
        let link=try XCTUnwrap(PDFCitation(request,in:book))
        book=try XCTUnwrap(link.applying(to:book))
        let paragraph=link.paragraph.key
        let (revised,info)=try later(original,indices:indices)
        book.account?.library?.files=[info]
        let point=try XCTUnwrap(StudyReviewPoint(book:book,earlier:original.source,updated:revised.source,paragraph:paragraph))
        let plan=try StudyRevision(earlier:original,updated:revised,marks:book.study?.marks[original.source.id] ?? [:],existing:[:],point:point)
        return (book,paragraph,plan)
    }

    func testUniqueRevisionMatchOpensMovedPassageWithOrWithoutPrivateMarks() throws {
        for hasMarks in [true,false] {
            let (before,paragraph,plan)=try prepareReview([1,0],annotated:hasMarks)
            let original=try XCTUnwrap(before.pdfCitation(for:paragraph))
            XCTAssertEqual(plan.matchingPage,1)
            XCTAssertEqual(plan.proposed,hasMarks ? [0:1]:[:])
            let (after,match)=try plan.applying(plan.proposed,to:before,paragraph:paragraph)
            XCTAssertEqual(match?.area,original.area)
            XCTAssertEqual(match?.page,1)
            XCTAssertEqual(after.studyPane.page,1)
            XCTAssertEqual(after.studyPane.zoom,2)
            XCTAssertEqual(after.studyPane.source,plan.updated.source)
            XCTAssertEqual(after.study?.marks[plan.earlier.source.id],before.study?.marks[plan.earlier.source.id])
            XCTAssertEqual(after.study?.marks[plan.updated.source.id]?[1],before.study?.marks[plan.earlier.source.id]?[0])
            XCTAssertEqual(after.local?.write,before.local?.write)
            let reloaded=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(after))
            XCTAssertEqual(reloaded.pdfCitation(for:paragraph),original)
            XCTAssertEqual(reloaded.studyPane,after.studyPane)
        }
    }

    func testManualChoiceOpensChosenPageAndNeverMovesAnAmbiguousCitation() throws {
        let (book,paragraph,plan)=try prepareReview([0,1,0])
        XCTAssertNil(plan.matchingPage)
        XCTAssertTrue(plan.proposed.isEmpty)
        let (next,match)=try plan.applying([0:2],to:book,paragraph:paragraph)
        XCTAssertEqual(next.studyPane.page,2)
        XCTAssertNil(match)
        XCTAssertEqual(next.study?.marks[plan.updated.source.id]?[2]?.caption,"Check rising tide")
        XCTAssertEqual(next.pdfCitation(for:paragraph),book.pdfCitation(for:paragraph))
        let (original,link,missing)=try prepareReview([1])
        let kept=try missing.applying([:],to:original,paragraph:link)
        XCTAssertNil(kept.match)
        XCTAssertNil(kept.book.study?.marks[missing.updated.source.id])
        XCTAssertEqual(kept.book.pdfCitation(for:link)?.source,missing.earlier.source)
        // Duplicate in the earlier version, even if only one instance was annotated.
        let duplicate=try StudyRevision(earlier:plan.updated,updated:plan.earlier,marks:plan.marks,existing:[:])
        XCTAssertTrue(duplicate.proposed.isEmpty)
    }

    func testRevisionReviewRejectsStaleHeadAccessDestinationAndPrivateLayer() throws {
        let (book,paragraph,plan)=try prepareReview([1,0])
        var stale=book
        stale.account?.offlineUntil=0
        XCTAssertThrowsError(try plan.applying(plan.proposed,to:stale,paragraph:paragraph))
        stale=book
        stale.account?.library?.files=[]
        XCTAssertThrowsError(try plan.applying(plan.proposed,to:stale,paragraph:paragraph))
        stale=book
        stale.study?.marks[plan.updated.source.id]=[1:try XCTUnwrap(plan.updated.page(1)).blank()]
        XCTAssertThrowsError(try plan.applying(plan.proposed,to:stale,paragraph:paragraph))
        stale=book
        stale.study?.marks[plan.earlier.source.id]?[0]?.caption="New local note"
        XCTAssertThrowsError(try plan.applying(plan.proposed,to:stale,paragraph:paragraph))
        XCTAssertThrowsError(try plan.applying(plan.proposed,to:book,paragraph:nil))
        XCTAssertThrowsError(try plan.applying([0:900],to:book,paragraph:paragraph))
        XCTAssertEqual(book.studyPane.source,plan.earlier.source)
        XCTAssertEqual(book.study?.marks[plan.earlier.source.id]?[0]?.caption,"Check rising tide")
    }

    func testChosenRotatedPageProjectsHighlightThroughTheOriginalCrop() throws {
        let (_,_,original,_)=try projectQuote()
        let (rotated,_)=try later(original,indices:[0],turn:180)
        let firstPage=try XCTUnwrap(original.page(0)),rotatedPage=try XCTUnwrap(rotated.page(0))
        let selection=try XCTUnwrap(firstPage.matches("North bend").first)
        var mark=firstPage.blank()
        mark.regions=[selection]
        let plan=try StudyRevision(earlier:original,updated:rotated,marks:[0:mark],existing:[:])
        XCTAssertTrue(plan.proposed.isEmpty)
        let copy=try plan.transferred(0,to:0)
        let result=try XCTUnwrap(copy.regions.first)
        let located=try XCTUnwrap(rotatedPage.matches("North bend").first)
        XCTAssertEqual(result.region.midX,located.region.midX,accuracy:0.001)
        XCTAssertEqual(result.region.midY,located.region.midY,accuracy:0.001)
        XCTAssertEqual(result.region.width,located.region.width,accuracy:0.001)
        XCTAssertEqual(result.region.height,located.region.height,accuracy:0.001)
        XCTAssertEqual(rotatedPage.quote(result.region)?.text,"North bend")
        XCTAssertEqual(plan.marks[0],mark)
    }
}
