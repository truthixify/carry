import PencilKit
import XCTest
@testable import Carry

// Capture the generated viewport only. No screen, app window, document or photo library reads.
extension DeviceStorageTests {
    @MainActor func testGridResizeAndHistory() async throws {
        _ = try await guest()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let host = try XCTUnwrap(scene.keyWindow)
        let width = min(700,host.bounds.width-24,(host.bounds.height-24)*0.75)
        let initial = CGSize(width:width,height:width*4/3)
        let viewport = PaperViewport(frame:CGRect(origin:.zero,size:initial))
        let tools = InkTools()
        var page = InkPage()
        page.paper = .grid
        tools.finger = false
        viewport.display(page,tools:tools)
        host.addSubview(viewport)
        defer { viewport.removeFromSuperview() }

        func resize(_ size:CGSize) {
            viewport.frame = CGRect(origin:CGPoint(x:12,y:12),size:size)
            viewport.setNeedsLayout()
            viewport.layoutIfNeeded()
            viewport.fit(full:true)
        }
        func mark(x:CGFloat,y:CGFloat) -> PKStroke {
            let points = (-2...2).map { n in
                PKStrokePoint(location:CGPoint(x:x+CGFloat(n)*2,y:y),timeOffset:Double(n+2)*0.02,
                              size:CGSize(width:13,height:13),opacity:1,force:0.7,azimuth:0,altitude:1)
            }
            return PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:points,creationDate:Date()))
        }

        resize(initial)
        XCTAssertEqual(viewport.canvas.drawingPolicy,.pencilOnly)
        tools.finger = true
        viewport.display(page,tools:tools)
        XCTAssertEqual(viewport.canvas.drawingPolicy,.anyInput)
        tools.finger = false
        viewport.display(page,tools:tools)
        XCTAssertEqual(viewport.canvas.drawingPolicy,.pencilOnly)
        let original = PKDrawing(strokes:[mark(x:312,y:432),mark(x:456,y:600)])
        var updates = [Int]()
        viewport.onEdit = { updates.append($0.strokes.count) }
        viewport.canvas.drawing = original
        viewport.canvasViewDrawingDidChange(viewport.canvas)
        viewport.undo()
        XCTAssertEqual(viewport.canvas.drawing.strokes.count,0)
        viewport.redo()
        XCTAssertEqual(viewport.canvas.drawing,original)
        XCTAssertEqual(updates,[2,0,2])

        func capture(_ name:String) async throws {
            try await Task.sleep(for:.milliseconds(450))
            XCTAssertEqual(viewport.canvas.drawing,original)
            let format = UIGraphicsImageRendererFormat()
            format.scale = scene.screen.scale
            let image = UIGraphicsImageRenderer(bounds:viewport.bounds,format:format).image { _ in
                XCTAssertTrue(viewport.drawHierarchy(in:viewport.bounds,afterScreenUpdates:true))
            }
            let attachment = XCTAttachment(data:try XCTUnwrap(image.pngData()),uniformTypeIdentifier:"public.png")
            attachment.name = "Grid " + name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        try await capture("fitted")
        viewport.zoom(by:1.65)
        try await capture("zoomed")
        let current = viewport.canvas.contentOffset
        viewport.canvas.setContentOffset(CGPoint(x:current.x+12,y:current.y+16),animated:false)
        try await capture("panned")
        resize(CGSize(width:width,height:width*0.68))
        try await capture("landscape")
        resize(CGSize(width:min(width,320),height:408))
        try await capture("compact")
        resize(initial)
        try await capture("restored")
        XCTAssertEqual(updates,[2,0,2])
    }
}
