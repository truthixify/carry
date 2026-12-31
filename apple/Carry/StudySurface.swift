import SwiftUI
import PencilKit

enum StudyTool:String,CaseIterable {
    case read="Scroll",ink="Pen",marker="Highlighter",erase="Erase",region="Select region"
    var symbol:String {
        switch self {
        case .read:return "hand.draw"
        case .ink:return "pencil.tip"
        case .marker:return "highlighter"
        case .erase:return "eraser"
        case .region:return "rectangle.dashed"
        }
    }
}

struct StudySurface:UIViewRepresentable {
    let leaf:StudyLeaf
    let marks:StudyMark
    let pane:StudyPane
    let tool:StudyTool
    let touch:Bool
    let highlight:CGRect?
    let changeInk:(Data)->Void
    let select:(CGRect)->Void
    let position:(Double,Double,Double)->Void
    func makeUIView(context:Context)->StudyScroll {StudyScroll(leaf:leaf,pane:pane)}
    func updateUIView(_ view:StudyScroll,context:Context) {view.update(self)}
}

final class StudyScroll:UIScrollView,UIScrollViewDelegate,PKCanvasViewDelegate {
    private let sheet=UIView(),background=UIImageView(),canvas=PKCanvasView(),box=UIView(),drag=UIView()
    private let leaf:StudyLeaf
    private var lower=CGPoint.zero
    private var regions:[StudyQuote]?
    private var previous:CGSize = .zero
    private var zoom:Double
    private var x:Double
    private var y:Double
    private var state:StudySurface?
    private var data:Data?
    private var loading=false
    private var mode:StudyTool?
    init(leaf:StudyLeaf,pane:StudyPane) {
        self.leaf=leaf
        zoom=pane.zoom;x=pane.x;y=pane.y
        super.init(frame:.zero)
        contentInsetAdjustmentBehavior = .never
        delegate=self
        sheet.frame=leaf.rect
        sheet.overrideUserInterfaceStyle = .light
        sheet.clipsToBounds=true
        addSubview(sheet)
        for view in [background,canvas,drag,box] {
            sheet.addSubview(view)
            view.frame=leaf.rect
        }
        contentSize=leaf.rect.size
        canvas.isOpaque=false
        canvas.isScrollEnabled=false
        canvas.backgroundColor = .clear
        canvas.contentSize=leaf.rect.size
        canvas.delegate=self
        canvas.accessibilityLabel="Mark up PDF page"
        canvas.accessibilityIdentifier="PDF drawing layer"
        drag.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(selectRegion)))
        box.isUserInteractionEnabled=false
        box.backgroundColor=UIColor.systemYellow.withAlphaComponent(0.29)
        box.layer.borderColor=UIColor.systemOrange.cgColor
        box.layer.borderWidth=1.5
        box.isHidden=true
        accessibilityIdentifier="Study page"
        background.isAccessibilityElement=true
        background.accessibilityLabel="Page \(leaf.index+1)"
        background.accessibilityValue=String((leaf.page.string ?? "Scanned page").prefix(3000))
    }
    required init?(coder:NSCoder){fatalError("Programmatic view")}
    func update(_ new:StudySurface) {
        state=new
        if regions != new.marks.regions {
            regions=new.marks.regions
            background.image=leaf.render(regions:new.marks.regions)
        }
        if data != new.marks.ink {
            loading=true
            data=new.marks.ink
            canvas.drawing=(try? PKDrawing(data:new.marks.ink)) ?? PKDrawing()
            loading=false
        }
        if mode != new.tool {
            mode=new.tool
            switch new.tool {
            case .ink:canvas.tool=PKInkingTool(.pen,color:.systemBlue,width:3)
            case .marker:canvas.tool=PKInkingTool(.marker,color:UIColor.systemYellow.withAlphaComponent(0.55),width:20)
            case .erase:canvas.tool=PKEraserTool(.vector)
            default:break
            }
        }
        let draw=new.tool != .read && new.tool != .region
        canvas.isUserInteractionEnabled=draw
        let policy:PKCanvasViewDrawingPolicy=new.touch ? .anyInput:.pencilOnly
        if canvas.drawingPolicy != policy {canvas.drawingPolicy=policy}
        drag.isUserInteractionEnabled=new.tool == .region
        panGestureRecognizer.minimumNumberOfTouches=(draw && new.touch || new.tool == .region) ? 2:1
        panGestureRecognizer.allowedTouchTypes=[NSNumber(value:UITouch.TouchType.direct.rawValue),NSNumber(value:UITouch.TouchType.indirectPointer.rawValue)]
        if let area=new.highlight {box.frame=leaf.expand(area);box.isHidden=false}
        else if drag.gestureRecognizers?.contains(where:{$0.state == .changed}) != true {box.isHidden=true}
        if abs(new.pane.zoom-zoom)>0.005 || abs(new.pane.x-x)>0.001 || abs(new.pane.y-y)>0.001 {
            zoom=new.pane.zoom;x=new.pane.x;y=new.pane.y
            previous = .zero
            setNeedsLayout()
        }
    }
    @objc private func selectRegion(_ sender:UIPanGestureRecognizer) {
        let location=sender.location(in:sheet)
        if sender.state == .began {lower=location}
        let frame=CGRect(x:lower.x,y:lower.y,width:location.x-lower.x,height:location.y-lower.y).standardized.intersection(leaf.rect)
        if !frame.isEmpty {box.frame=frame;box.isHidden=false}
        if sender.state == .ended,!frame.isEmpty {state?.select(leaf.unit(frame))}
    }
    func canvasViewDrawingDidChange(_ canvasView:PKCanvasView) {
        guard !loading,canvasView.isUserInteractionEnabled else {return}
        let value=canvasView.drawing.strokes.isEmpty ? Data():canvasView.drawing.dataRepresentation()
        guard value != data else {return}
        data=value
        state?.changeInk(value)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width>1,bounds.height>1,bounds.size != previous else {return}
        previous=bounds.size
        let fit=min(bounds.width/leaf.rect.width,bounds.height/leaf.rect.height)
        maximumZoomScale=max(6,fit*6)
        minimumZoomScale=fit
        zoomScale=fit*max(1,min(6,zoom))
        centerPaper()
        let horizontal=contentSize.width*x-bounds.width/2
        let vertical=contentSize.height*y-bounds.height/2
        contentOffset=CGPoint(x:max(-contentInset.left,min(horizontal,contentSize.width-bounds.width+contentInset.right)),
                              y:max(-contentInset.top,min(vertical,contentSize.height-bounds.height+contentInset.bottom)))
    }
    func viewForZooming(in scrollView:UIScrollView)->UIView? {sheet}
    private func centerPaper() {
        let h=max(0,(bounds.width-contentSize.width)/2),v=max(0,(bounds.height-contentSize.height)/2)
        let desired=UIEdgeInsets(top:v,left:h,bottom:v,right:h)
        if desired != contentInset {contentInset=desired}
    }
    func scrollViewDidZoom(_ scrollView:UIScrollView) {
        centerPaper()
        if zoomScale>minimumZoomScale*6 {zoomScale=minimumZoomScale*6}
    }
    private func remember() {
        guard contentSize.width>0,contentSize.height>0,minimumZoomScale>0 else {return}
        zoom=max(1,min(6,zoomScale/minimumZoomScale))
        x=max(0,min(1,(contentOffset.x+bounds.width/2)/contentSize.width))
        y=max(0,min(1,(contentOffset.y+bounds.height/2)/contentSize.height))
        state?.position(zoom,x,y)
    }
    func scrollViewDidEndZooming(_ scrollView:UIScrollView,with view:UIView?,atScale scale:CGFloat){remember()}
    func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool){if !decelerate {remember()}}
    func scrollViewDidEndDecelerating(_ scrollView:UIScrollView){remember()}
}
