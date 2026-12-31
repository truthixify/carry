import XCTest
import PencilKit
import Darwin
@testable import Carry

// An application-code measurement with synthetic strokes. It doesn't
// measure Pencil sampling, screen presentation or palm rejection.
final class InkWorkloadTests:XCTestCase {
    private func stroke(_ index:Int)->PKStroke {
        let x=CGFloat(22+(index%32)*23)
        let y=CGFloat(60+(index/32)*29)
        let points=(0..<12).map { i in
            let offset=CGFloat(i)*1.6
            let row=sin((CGFloat(index%9)+CGFloat(i))*0.72)*7
            return PKStrokePoint(location:CGPoint(x:x+offset,y:y+row),timeOffset:Double(i)*0.01,
                                 size:CGSize(width:2.2,height:2.2),opacity:1,force:0.45,azimuth:0,altitude:1)
        }
        let pen=PKInk(.pen,color:index%17==0 ? .blue:.black)
        let path=PKStrokePath(controlPoints:points,creationDate:Date(timeIntervalSince1970:1_730_000_000+Double(index)))
        return PKStroke(ink:pen,path:path)
    }

    private func residentBytes()->UInt64? {
        var info=mach_task_basic_info()
        var count=mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/MemoryLayout<integer_t>.size)
        let result=withUnsafeMutablePointer(to:&info) { item in
            item.withMemoryRebound(to:integer_t.self,capacity:Int(count)) { pointer in
                task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),pointer,&count)
            }
        }
        return result==KERN_SUCCESS ? info.resident_size:nil
    }

    private func report(_ name:String,_ timings:[UInt64]) {
        let values=timings.sorted()
        guard values.count==30 else {return XCTFail("Expected 30 complete timings.")}
        let median=(values[14]+values[15])/2
        print("DENSE \(name) n=30 microseconds median=\(median/1000) p95=\(values[28]/1000) max=\(values[29]/1000)")
    }

    @MainActor func testDensePageSavesAndReopensEachOriginal() async throws {
        let directory=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:directory)}
        let store=DeviceStore(directory:directory)
        try store.remember(.local)
        let desk=Desk(files:store)
        desk.edit(text:"Invented exercise")
        let note=try XCTUnwrap(desk.book.selected)
        var page=InkPage()
        page.drawing=PKDrawing(strokes:(0..<960).map(stroke)).dataRepresentation()
        let originalBytes=page.drawing.count
        desk.putPage(page,in:note)
        let bounds=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first?.screen.bounds)
        let view=PaperViewport(frame:bounds)
        let tools=InkTools()
        view.display(try XCTUnwrap(desk.book.activePage),tools:tools)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        var captures=0
        view.onEdit={ drawing in
            captures+=1
            page.drawing=drawing.dataRepresentation()
            desk.putPage(page,in:note,position:view.position)
        }
        defer {view.onEdit=nil}
        let before=try XCTUnwrap(residentBytes())
        var peak=before
        var accepted:[UInt64]=[],reopened:[UInt64]=[]
        for index in 960..<990 {
            try autoreleasepool {
                var next=view.canvas.drawing
                next.strokes.append(stroke(index))
                let start=DispatchTime.now().uptimeNanoseconds
                view.canvas.drawing=next
                view.canvasViewDrawingDidChange(view.canvas)
                view.display(try XCTUnwrap(desk.book.activePage),tools:tools)
                accepted.append(DispatchTime.now().uptimeNanoseconds-start)
                XCTAssertTrue(desk.stored)
                XCTAssertEqual(captures,index-959)
                XCTAssertEqual(view.canvas.drawing.strokes.count,index+1)
                let reload=DispatchTime.now().uptimeNanoseconds
                let restored=try store.read(nil)
                let saved=try XCTUnwrap(restored.activePage)
                let drawing=try PKDrawing(data:saved.drawing)
                reopened.append(DispatchTime.now().uptimeNanoseconds-reload)
                XCTAssertEqual(restored.selected,note)
                XCTAssertEqual(saved.id,page.id)
                XCTAssertEqual(saved.drawing,page.drawing)
                XCTAssertEqual(drawing.strokes.count,index+1)
                peak=max(peak,try XCTUnwrap(residentBytes()))
            }
            await Task.yield()
        }
        let durable=try XCTUnwrap(try store.read(nil).activePage)
        let proof=try await InkRenderer.shared.preview(durable)
        let image=try XCTUnwrap(UIImage(data:proof))
        XCTAssertEqual(image.size.width,1152)
        XCTAssertEqual(image.size.height,1536)
        let retry=try EditableSheets.open(try EditableSheets(from:PaperExport(pages:[durable])).bytes())
        let edited=try XCTUnwrap(retry.pages.first)
        XCTAssertEqual(edited.drawing,durable.drawing)
        XCTAssertNotEqual(edited.id,durable.id)
        XCTAssertEqual(try PKDrawing(data:edited.drawing).strokes.count,990)
        XCTAssertEqual(captures,30)
        report("canvas_and_save",accepted)
        report("read_and_decode",reopened)
        print("DENSE bytes original=\(originalBytes) final=\(durable.drawing.count) png=\(proof.count) processRSSBefore=\(before) highestSampleRSS=\(peak)")
    }
}
