import XCTest
import PDFKit
import CoreImage.CIFilterBuiltins
@testable import Carry

final class PaperTwinTests:XCTestCase {
    func page(number:Int=1,total:Int=1,batch:String=newID(),space:String=newID())->PrintPage {
        let rows=(0..<8).map{i in PrintRow(task:newID(),title:"Lab exercise \(i+1)",due:"2027-05-16",done:false,revision:1,schedule:0)}
        return PrintPage(id:newID(),batch:batch,space:space,day:"2027-05-14",edition:2,number:number,total:total,at:1000,rows:rows)
    }
    func scan(_ page:PrintPage,angled:Bool)throws->CGImage {
        let bytes=try PaperDocument.pdf([page],project:"River survey")
        let document=try XCTUnwrap(PDFDocument(data:bytes))
        let pdf=try XCTUnwrap(document.page(at:0))
        let format=UIGraphicsImageRendererFormat()
        format.scale=2.5;format.opaque=true
        let raster=UIGraphicsImageRenderer(size:PaperDocument.size,format:format).image{target in
            let g=target.cgContext
            g.saveGState()
            g.translateBy(x:0,y:PaperDocument.size.height);g.scaleBy(x:1,y:-1)
            withExtendedLifetime(document) {pdf.draw(with:.mediaBox,to:g)}
            g.restoreGState()
            for i in [0,2,4,5,7] {
                let box=PaperDocument.square(i)
                g.setStrokeColor(UIColor(white:i==4 ? 0.72:0.08,alpha:1).cgColor)
                g.setLineWidth(2.6);g.setLineCap(.round)
                g.move(to:CGPoint(x:box.minX+5,y:box.minY+16))
                if i != 5 {g.addLine(to:CGPoint(x:box.minX+13,y:box.minY+24))}
                g.addLine(to:CGPoint(x:box.minX+27,y:box.minY+6))
                g.strokePath()
            }
            g.setFillColor(UIColor.black.cgColor)
            g.fillEllipse(in:PaperDocument.square(6).insetBy(dx:5,dy:5))
        }
        let image=try XCTUnwrap(raster.cgImage)
        if !angled {return image}
        let warp=CIFilter.perspectiveTransform()
        let w=CGFloat(image.width),h=CGFloat(image.height)
        warp.inputImage=CIImage(cgImage:image)
        warp.topLeft=CGPoint(x:65,y:h-122);warp.topRight=CGPoint(x:w-59,y:h-13)
        warp.bottomLeft=CGPoint(x:16,y:8);warp.bottomRight=CGPoint(x:w-130,y:105)
        let output=try XCTUnwrap(warp.outputImage)
        return try XCTUnwrap(PaperReader.context.createCGImage(output,from:CGRect(x:0,y:0,width:w,height:h)))
    }
    func testNeutralMarkersStableListAndAccessibleMultipagePDF()throws {
        let first=page(number:1,total:2),last=page(number:2,total:2,batch:first.batch,space:first.space)
        let bytes=try PaperDocument.pdf([first,last],project:"Private seminar")
        let document=try XCTUnwrap(PDFDocument(data:bytes))
        XCTAssertEqual(document.pageCount,2)
        for (i,p) in [first,last].enumerated(){
            let text=try XCTUnwrap(document.page(at:i)?.string)
            XCTAssertTrue(text.contains("Private seminar"))
            XCTAssertTrue(text.contains("Lab exercise 8"))
            XCTAssertTrue(text.contains(p.code))
            for corner in 0..<4 {
                let raw=PaperDocument.marker(p,corner)
                XCTAssertEqual(PaperDocument.identify(raw)?.page,p.id)
                XCTAssertFalse(raw.contains(p.space.uppercased()))
                XCTAssertFalse(raw.contains(p.rows[0].task.uppercased()))
                XCTAssertFalse(raw.contains(p.day))
            }
        }
        XCTAssertThrowsError(try PaperDocument.pdf([last,first],project:"Wrong order"))
        XCTAssertNil(PaperDocument.identify("CP1:4:"+newID()))
        XCTAssertNil(PaperReader.corners([(PaperDocument.marker(first,0),CGPoint.zero)]))
    }
    func testLongMixedTextAndRegionalDateStayOnTheSameTaskAndPage()throws {
        let document=page()
        let name="École de la rivière · خريطة"
        let task="Révision des observations de la dernière séance · ماء ١٢ · 12,50 EUR · fin du relevé"
        let row=PrintRow(task:newID(),title:task,due:"2027-05-16",done:false,revision:1,schedule:0)
        let output=PrintPage(id:document.id,batch:document.batch,space:document.space,day:document.day,
                             edition:document.edition,number:1,total:1,at:document.at,rows:[row])
        let proofs=(0...3).map{PaperDocument.marker(output,$0)}
        var region=AccountPreferences.device(zone:TimeZone(identifier:"America/Los_Angeles")!)
        region.language="fr";region.systemLanguage=false;region.dateFormat="long"
        XCTAssertEqual(region.dayLabel(document.day),"14 mai 2027")
        for language in ["fr","ar"] {
            region.language=language
            let data=try PaperDocument.pdf([output],project:name,region:region)
            let pdf=try XCTUnwrap(PDFDocument(data:data))
            XCTAssertEqual(pdf.pageCount,1)
            let sheet=try XCTUnwrap(pdf.page(at:0))
            let text=try XCTUnwrap(sheet.string).replacingOccurrences(of:"\n",with:" ")
            for term in ["École","Révision","12,50","fin du relevé",output.code] {
                XCTAssertTrue(text.contains(term),"Missing \(term) in \(language)")
            }
            XCTAssertTrue(text.unicodeScalars.contains{(0x600...0x6FF).contains($0.value)})
            if language=="fr" {
                XCTAssertTrue(text.contains("14 mai 2027"))
                XCTAssertTrue(text.contains("16 mai 2027"))
                XCTAssertTrue(text.contains("PLAN DE TRAVAIL"))
            }
            XCTAssertEqual((0...3).map{PaperDocument.marker(output,$0)},proofs)
            let title=try XCTUnwrap(sheet.selection(for:sheet.bounds(for:.mediaBox)))
            XCTAssertTrue(sheet.bounds(for:.mediaBox).contains(title.bounds(for:sheet)))
            XCTAssertEqual(output.rows[0].title,task)
        }
    }

    func testRenderedPDFThroughBarcodePerspectiveCorrectionAndMarkDetection()throws {
        let p=page()
        for angle in [false,true] {
            let original=try scan(p,angled:angle)
            let view=try PaperReader.analyze(original,crop:PaperCrop(),pages:[page(),p],recognize:false)
            XCTAssertEqual(view.page,p.id,"Marker match, angled \(angle)")
            XCTAssertEqual(view.marks.map(\.seen),["tick","blank","tick","blank","unclear","unclear","unclear","tick"])
            XCTAssertEqual(view.marks.filter{$0.choice=="accept"}.map(\.index),[0,2,7])
            XCTAssertEqual(view.marks.filter{$0.choice=="review"}.map(\.index),[4,5,6])
            XCTAssertEqual(view.samples.count,8)
        }
    }
    func testUnreadablePageOrUnrelatedScopeDoesNotResolveAnyRow()throws {
        let p=page(),original=try scan(p,angled:false)
        let other=try PaperReader.analyze(original,crop:PaperCrop(),pages:[page()],recognize:false)
        XCTAssertNil(other.page);XCTAssertTrue(other.marks.isEmpty)
        let partial=try PaperReader.analyze(original,crop:PaperCrop(top:0.24),pages:[p],recognize:false)
        XCTAssertTrue(partial.marks.isEmpty)
        let free=try PaperReader.analyze(original,crop:PaperCrop(),pages:[p],notebook:true,recognize:false)
        XCTAssertNil(free.page);XCTAssertTrue(free.marks.isEmpty)
        XCTAssertEqual(PaperReading(0,seen:"tick",confidence:1000,matched:false).choice,"review")
    }
}
