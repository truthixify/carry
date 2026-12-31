#if !targetEnvironment(simulator) || !DEBUG || !CARRY_RECOVERY
#error("Paper checks require the simulator-only recovery build.")
#endif
import XCTest
import PDFKit
import CoreImage.CIFilterBuiltins
@testable import Carry

extension OfflineSessionTests {
    @MainActor func readPrintedPlan(_ desk:Desk,_ page:PrintPage,second:Bool)throws {
        let data=try PaperDocument.pdf([page],project:"Survey")
        let document=try XCTUnwrap(PDFDocument(data:data))
        let pdf=try XCTUnwrap(document.page(at:0))
        let format=UIGraphicsImageRendererFormat()
        format.scale=2.5;format.opaque=true
        let checked=second ? [0,2]:[0]
        let render=UIGraphicsImageRenderer(size:PaperDocument.size,format:format).image{canvas in
            let g=canvas.cgContext
            g.saveGState();g.translateBy(x:0,y:PaperDocument.size.height);g.scaleBy(x:1,y:-1)
            withExtendedLifetime(document){pdf.draw(with:.mediaBox,to:g)}
            g.restoreGState();g.setStrokeColor(UIColor.black.cgColor)
            g.setLineWidth(2.6);g.setLineCap(.round)
            for i in checked {
                let box=PaperDocument.square(i)
                g.move(to:CGPoint(x:box.minX+5,y:box.minY+16))
                g.addLine(to:CGPoint(x:box.minX+13,y:box.minY+24))
                g.addLine(to:CGPoint(x:box.minX+27,y:box.minY+6));g.strokePath()
            }
        }
        var image=try XCTUnwrap(render.cgImage)
        if second {
            let transform=CIFilter.perspectiveTransform()
            let w=CGFloat(image.width),h=CGFloat(image.height)
            transform.inputImage=CIImage(cgImage:image)
            transform.topLeft=CGPoint(x:65,y:h-122);transform.topRight=CGPoint(x:w-59,y:h-13)
            transform.bottomLeft=CGPoint(x:16,y:8);transform.bottomRight=CGPoint(x:w-130,y:105)
            let output=try XCTUnwrap(transform.outputImage)
            image=try XCTUnwrap(PaperReader.context.createCGImage(output,from:CGRect(x:0,y:0,width:w,height:h)))
        }
        let result=try PaperReader.analyze(image,crop:PaperCrop(),pages:desk.book.paperShelf.pages,recognize:false)
        XCTAssertEqual(result.page,page.id)
        XCTAssertEqual(result.marks.filter{$0.choice=="accept"}.map(\.index),checked)
        let raw=try XCTUnwrap(UIImage(cgImage:image).pngData())
        try desk.keepScan(space:page.space,id:newID(),file:newID(),bytes:raw,name:"Study sheet.png",
                          page:page,automatic:true,readings:result.marks,suggestions:[])
    }

    @MainActor func keepOfflineDiagram(_ desk:Desk,space:String)throws {
        let image=UIGraphicsImageRenderer(size:CGSize(width:260,height:300)).image {canvas in
            UIColor.white.setFill();canvas.fill(CGRect(x:0,y:0,width:260,height:300))
            let g=canvas.cgContext
            g.setStrokeColor(UIColor.blue.cgColor);g.setLineWidth(3)
            g.move(to:CGPoint(x:30,y:70));g.addLine(to:CGPoint(x:155,y:110))
            g.addLine(to:CGPoint(x:100,y:140));g.closePath();g.strokePath()
        }
        let reading=try PaperReader.analyze(try XCTUnwrap(image.cgImage),crop:PaperCrop(),pages:desk.book.paperShelf.pages,
                                           notebook:true,recognize:false)
        XCTAssertNil(reading.page);XCTAssertTrue(reading.marks.isEmpty)
        // Exercise the review of supplied suggestions separately from OCR.
        try desk.keepScan(space:space,id:newID(),file:newID(),bytes:try XCTUnwrap(image.pngData()),name:"Sketch.png",
                          page:nil,automatic:false,readings:[],suggestions:["Redraw the bend","Verify lenght"])
    }
}
