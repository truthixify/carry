import XCTest
import PencilKit
@testable import Carry

final class InkSearchTests:XCTestCase {
    func testLocationIsBoundToTheOriginalSheet() throws {
        var page=InkPage()
        let region=try XCTUnwrap(InkRegion(page:page,visionRect:CGRect(x:0.25,y:0.625,width:0.5,height:0.125)))
        XCTAssertEqual(region.box,CGRect(x:192,y:256,width:384,height:128))
        let line=InkWord(source:region,language:"en-US",text:"Rivcr eight",confidence:0.45)
        XCTAssertTrue(line.matches("eight",pages:[page]))
        XCTAssertFalse(line.matches("eight",pages:[page.duplicate()]))
        let paragraph=line.source.paragraph("River eight")
        let data=try JSONEncoder().encode(paragraph)
        let checked=try JSONDecoder().decode(SectionBlock.self,from:data)
        XCTAssertEqual(InkRegion(block:checked),region)
        XCTAssertEqual(checked.bodyText,"River eight")
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("Rivcr"))
        XCTAssertNil(InkRegion(block:try XCTUnwrap([checked].copiedSections(pages:[:],guest:true).first)))
        page.stamp=newID()
        XCTAssertFalse(line.matches("eight",pages:[page]))
        XCTAssertFalse(region.matches(page))
        page.stamp=region.stamp
        page.removed=true
        XCTAssertFalse(line.matches("eight",pages:[page]))
        XCTAssertNil(InkRegion(page:page,visionRect:CGRect(x:0.2,y:0.6,width:0.6,height:0.1)))
    }
    func testUnsupportedLanguageCannotChangeOrReadInk() async throws {
        let sheet=InkPage()
        let original=sheet.drawing
        do {
            _=try await PrivateReader().recognize(sheet,language:"unsupported-test")
            XCTFail("Unlisted recognition language used")
        } catch PrivateReader.Problem.language {}
        XCTAssertEqual(sheet.drawing,original)
    }
    func testReadSyntheticPenLettersOnTwoSheets() async throws {
        let reader=PrivateReader()
        let languages=try await reader.languages()
        let english=try XCTUnwrap(languages.first(where:{$0.hasPrefix("en")}))
        for y in [CGFloat(140),CGFloat(620)] {
            var sheet=InkPage()
            sheet.drawing=SampleHandwriting.river(y:y).dataRepresentation()
            let read=try await reader.recognize(sheet,language:english)
            let hit=try XCTUnwrap(read.first(where:{$0.text.localizedStandardContains("river")}))
            XCTAssertTrue(hit.source.matches(sheet))
            XCTAssertEqual(hit.source.box.midY,y+40,accuracy:25)
        }
    }
    func testVisionOnTwoSyntheticPrintedLines() async throws {
        let reader=PrivateReader()
        let languages=try await reader.languages()
        let english=try XCTUnwrap(languages.first(where:{$0.hasPrefix("en")}))
        let pages=[InkPage(),InkPage()]
        var hits=[InkWord]()
        for (i,word) in ["River bank","River map"].enumerated() {
            let bitmap=UIGraphicsImageRenderer(size:InkPage.size).image {context in
                UIColor.white.setFill()
                context.fill(CGRect(origin:.zero,size:InkPage.size))
                (word as NSString).draw(at:CGPoint(x:100,y:120+i*300),withAttributes:[
                    .font:UIFont.systemFont(ofSize:54),.foregroundColor:UIColor.black])
            }
            let lines=try await reader.read(try XCTUnwrap(bitmap.cgImage),on:pages[i],language:english)
            let result=try XCTUnwrap(lines.first(where:{$0.text.localizedStandardContains(word)}))
            XCTAssertEqual(result.source.page,pages[i].id)
            XCTAssertEqual(result.source.box.midY,CGFloat(150+300*i),accuracy:30)
            hits.append(result)
        }
        XCTAssertEqual(hits.filter{$0.matches("river",pages:pages)}.count,2)
        XCTAssertEqual(hits.filter{$0.matches("river",pages:[pages[0]])}.count,1)
    }
}
