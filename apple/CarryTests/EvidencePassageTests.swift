import XCTest
@testable import Carry

final class EvidencePassageTests:XCTestCase {
    typealias Location=FileViewData.Location
    func testPhraseMeansTheChosenOccurrenceWithUTF16OffsetsAndWholeMeansTheLine()throws {
        let line="📚 North 40, west 40 units"
        let locations=[Location(label:"Line 7",text:line,heading:"Results",line:7)]
        let choices=EvidencePassage.choices(locations,query:"40",limit:30)
        XCTAssertEqual(choices.count,2)
        let a=try XCTUnwrap(choices.first),b=try XCTUnwrap(choices.last)
        XCTAssertNotEqual(a.id,b.id)
        XCTAssertEqual(b.id.start,("📚 North 40, west " as NSString).length)
        XCTAssertEqual(b.position["number"],.int(7))
        XCTAssertEqual(b.position["at"],.string("line"))
        XCTAssertEqual(b.position["heading"],.string("Results"))
        XCTAssertEqual(b.position["whole"],.bool(false))
        XCTAssertEqual((line as NSString).substring(with:NSRange(location:b.id.start,length:b.id.end-b.id.start)),"40")
        let full=try XCTUnwrap(EvidencePassage.choices(locations,query:"",limit:1).first)
        XCTAssertEqual(full.position["whole"],.bool(true))
        XCTAssertEqual(full.position["end"],.int(line.utf16.count))
    }
    func testSearchReachesLaterPagesWithoutGuessingMissingLocations()throws {
        var pages=(1...40).map{(n:Int) in Location(label:"Page \(n)",text:"first example",page:n)}
        pages.append(Location(label:"Page 41",text:String(repeating:"x",count:16500)+" Éclair",page:41))
        pages.append(Location(label:"Unnumbered",text:"Éclair"))
        XCTAssertEqual(EvidencePassage.choices(pages,query:"",limit:30).count,30)
        XCTAssertEqual(EvidencePassage.choices(pages,query:"",limit:90).count,41)
        let hits=EvidencePassage.choices(pages,query:"éclair",limit:30)
        XCTAssertEqual(hits.count,1)
        XCTAssertEqual(hits.first?.position["number"],.int(41))
        XCTAssertEqual(hits.first?.position["at"],.string("page"))
        XCTAssertEqual(hits.first?.position["start"],.int(16501))
        XCTAssertTrue(try XCTUnwrap(hits.first).preview.contains("Éclair"))
        XCTAssertTrue(EvidencePassage.choices(pages,query:"absent",limit:30).isEmpty)
    }
}
extension LastBarTests {
    func testEvidenceChoiceCannotOutliveRevisionOwnerOrCurrentAccess()throws {
        let meta=source(Data("Count 40".utf8))
        var book=notebook([meta])
        let target=try XCTUnwrap(EvidenceFile(meta,space:space,in:book.account))
        XCTAssertNil(EvidenceFile(meta,space:newID(),in:book.account))
        let row=FileViewData.Location(label:"Line 1",text:"Count 40",line:1)
        let pos=try XCTUnwrap(EvidencePassage.choices([row],query:"40",limit:1).first?.position)
        let ref=try XCTUnwrap(target.reference(for:pos,received:meta,account:book.account))
        XCTAssertTrue(EvidenceFile.current(ref,in:space,account:book.account))
        var peer=book
        peer.account=Account(version:1,owner:newID(),name:"Other",device:newID(),identity:"development",cursor:"1",
            devices:[],spaces:[Space(id:space,title:"Another")],notes:[],reviews:[],
            worker:Worker(status:"disabled",checkedAt:nil),library:ProjectLibrary(files:[meta],closed:[],activity:[]))
        XCTAssertNil(target.reference(for:pos,received:meta,account:peer.account))
        let current=FileInfo(file:meta.file,space:space,name:meta.name,revision:"102",mime:meta.mime,digest:Data("Count 38".utf8).sha256,
            provider:meta.provider,kind:meta.kind,searchable:meta.searchable,bytes:meta.bytes,capturedAt:101,preview:false)
        book.account?.library?.files=[current]
        XCTAssertFalse(EvidenceFile.current(ref,in:space,account:book.account))
        XCTAssertNil(target.reference(for:pos,received:meta,account:book.account))
        book.account?.library?.files=[]
        XCTAssertFalse(EvidenceFile.current(ref,in:space,account:book.account))
        XCTAssertNil(target.reference(for:pos,received:current,account:book.account))
    }
}
