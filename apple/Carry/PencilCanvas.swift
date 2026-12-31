import PencilKit
import SwiftUI

enum InkTool: String, Codable, CaseIterable {
    case pen = "Pen", pencil = "Pencil", marker = "Highlighter", eraser = "Eraser", lasso = "Lasso"

    var symbol: String {
        switch self {
        case .pen: "pencil.tip"
        case .pencil: "pencil"
        case .marker: "highlighter"
        case .eraser: "eraser"
        case .lasso: "lasso"
        }
    }
}

enum InkColor: String, Codable, CaseIterable {
    case carbon = "Black", blue = "Blue", green = "Green", red = "Red", lilac = "Purple", gold = "Yellow"
    var ui: UIColor {
        switch self {
        case .carbon: UIColor(red:0.11,green:0.13,blue:0.15,alpha:1)
        case .blue: UIColor(red:0.10,green:0.31,blue:0.75,alpha:1)
        case .green: UIColor(red:0.08,green:0.43,blue:0.32,alpha:1)
        case .red: UIColor(red:0.82,green:0.19,blue:0.17,alpha:1)
        case .lilac: UIColor(red:0.51,green:0.30,blue:0.76,alpha:1)
        case .gold: UIColor(red:1,green:0.77,blue:0.12,alpha:1)
        }
    }
}

@Observable @MainActor final class InkTools {
    var tool: InkTool = .pen
    var color: InkColor = .carbon
    var marker: InkColor = .gold
    var width: CGFloat = 2.5
    var finger = UIDevice.current.userInterfaceIdiom == .phone
    var ruler = false
    var hasInk = false
    var shapeUnavailable = false
    var favorites: [InkPreset] = []
    var tap = PencilShortcut.eraser
    var squeeze = PencilShortcut.off
    private var previousTool: InkTool = .pen
    var preset: InkPreset { InkPreset(tool:tool,color:chosen,width:width) }
    var preferences: PenPreferences {
        PenPreferences(tool:tool,color:color,marker:marker,width:width,favorites:favorites,tap:tap,squeeze:squeeze)
    }
    func restore(_ saved:PenPreferences) {
        tool = saved.tool
        color = saved.color
        marker = saved.marker
        width = min(8,max(1,saved.width))
        favorites = Array(saved.favorites.filter(\.valid).prefix(6))
        tap = saved.tap
        squeeze = saved.squeeze
    }
    func choose(_ value:InkPreset) {
        guard value.valid else { return }
        tool = value.tool
        width = value.width
        pick(value.color)
    }
    func perform(_ shortcut:PencilShortcut) {
        switch shortcut {
        case .eraser:
            if tool == .eraser { tool = previousTool }
            else { previousTool = tool; tool = .eraser }
        case .favorite:
            guard !favorites.isEmpty else { return }
            let current = favorites.firstIndex(of:preset) ?? -1
            choose(favorites[(current+1)%favorites.count])
        case .undo: surface?.undo()
        case .off: break
        }
    }
    var canUndo = false
    var canRedo = false
    var zoom = 100
    var visiblePaper=CGRect(origin:.zero,size:InkPage.size)
    var chosen: InkColor { tool == .marker ? marker : color }
    @ObservationIgnored weak var surface: PaperViewport?

    func pick(_ ink: InkColor) {
        if tool == .marker { marker = ink }
        else {
            if tool == .eraser || tool == .lasso { tool = .pen }
            color = ink
        }
    }
    func makeTool() -> PKTool {
        switch tool {
        case .pen: PKInkingTool(.pen,color:color.ui,width:width)
        case .pencil: PKInkingTool(.pencil,color:color.ui,width:width * 1.8)
        case .marker: PKInkingTool(.marker,color:marker.ui.withAlphaComponent(0.55),width:width * 6)
        case .eraser: PKEraserTool(.vector)
        case .lasso: PKLassoTool()
        }
    }
}

// The guides and the portable image share document coordinates. PencilKit
// handles stroke sampling, lasso, pan and hit testing.
private final class PaperBacking: UIView {
    var highlight:CGRect? {didSet {if oldValue != highlight {setNeedsDisplay()}}}
    var style = Paper.ruled { didSet { if oldValue != style { setNeedsDisplay() } } }
    // Keep the backing store the size of the viewport even when zoomed in.
    var paperTransform = CGAffineTransform.identity {
        didSet { if oldValue != paperTransform { setNeedsDisplay() } }
    }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.concatenate(paperTransform)
        style.paint(in:context)
        if let highlight {
            context.setFillColor(UIColor.systemYellow.withAlphaComponent(0.23).cgColor)
            context.fill(highlight)
            context.setStrokeColor(UIColor.systemOrange.withAlphaComponent(0.9).cgColor)
            context.stroke(highlight,width:1.5/max(paperTransform.a,0.1))
        }
    }
}

final class PaperViewport: UIView, PKCanvasViewDelegate, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
    let canvas = PKCanvasView()
    private let sheet = PaperBacking()
    var highlight:CGRect? {
        get {sheet.highlight}
        set {sheet.highlight=newValue}
    }
    let textLayer=PaperTextLayer()
    private var lastSize = CGSize.zero
    private var drawing = PKDrawing()
    private var region=AccountPreferences.device()
    private var past: [PKDrawing] = []
    private var future: [PKDrawing] = []
    private var loaded = false
    private var pageStamp = ""
    private var configuring = false
    private var selectedTool = ""
    private var readOnly = false
    private var tools: InkTools?
    var onEdit: ((PKDrawing) -> Void)?
    private let warning = UILabel()
    private var pinchScale: CGFloat = 1
    private var pinchAnchor = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame:frame)
        clipsToBounds = true
        overrideUserInterfaceStyle = .light
        backgroundColor = UIColor(red:0.92,green:0.925,blue:0.90,alpha:1)
        sheet.isUserInteractionEnabled = false
        sheet.isOpaque = false
        sheet.backgroundColor = .clear
        sheet.contentMode = .redraw
        addSubview(sheet)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.contentSize = InkPage.size
        canvas.showsVerticalScrollIndicator = true
        canvas.showsHorizontalScrollIndicator = false
        canvas.alwaysBounceVertical = false
        canvas.delegate = self
        let pinch = UIPinchGestureRecognizer(target:self,action:#selector(zoomPage(_:)))
        pinch.allowedTouchTypes = [UITouch.TouchType.direct, .indirect, .indirectPointer].map { NSNumber(value:$0.rawValue) }
        pinch.delegate = self
        canvas.addGestureRecognizer(pinch)
        canvas.accessibilityIdentifier = "Handwriting canvas"
        canvas.accessibilityLabel = "Handwriting canvas"
        canvas.isAccessibilityElement = true
        let interaction = UIPencilInteraction()
        interaction.delegate = self
        addInteraction(interaction)
        addSubview(canvas)
        addSubview(textLayer)
        warning.text = "This drawing couldn’t be opened. The original has been preserved."
        warning.numberOfLines = 0
        warning.textAlignment = .center
        warning.backgroundColor = .systemBackground
        warning.isHidden = true
        addSubview(warning)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        if let tools, !readOnly { tools.perform(tools.tap) }
    }
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        if let tools, !readOnly { tools.perform(tools.tap) }
    }
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if let tools, !readOnly, squeeze.phase == .ended { tools.perform(tools.squeeze) }
    }

    func display(_ page:InkPage,tools:InkTools,region:AccountPreferences = .device()) {
        if self.region != region || !loaded {
            self.region=region
            canvas.accessibilityLabel=region.label("Handwriting canvas")
            canvas.accessibilityValue=region.strokeCount(drawing.strokes.count)
            warning.text=region.label("This drawing couldn’t be opened. The original has been preserved.")
        }
        self.tools = tools
        tools.surface = self
        sheet.style = page.paper
        if canvas.isRulerActive != tools.ruler { canvas.isRulerActive = tools.ruler }
        let tool = "\(tools.tool.rawValue)-\(tools.chosen.rawValue)-\(tools.width)"
        if selectedTool != tool {
            canvas.tool = tools.makeTool()
            selectedTool = tool
        }
        let policy: PKCanvasViewDrawingPolicy = tools.finger ? .anyInput : .pencilOnly
        if canvas.drawingPolicy != policy { canvas.drawingPolicy = policy }
        canvas.accessibilityHint=region.label(tools.finger ? "Draw with touch. Pan with two fingers." : "Write with Apple Pencil. Pan with a finger.")
        guard !loaded || pageStamp != page.stamp else { return }
        pageStamp = page.stamp
        guard page.format == "pencilkit-1", let input = try? PKDrawing(data:page.drawing) else {
            canvas.isUserInteractionEnabled = false
            readOnly = true
            warning.isHidden = false
            return
        }
        readOnly = false
        canvas.isUserInteractionEnabled = true
        warning.isHidden = true
        if !loaded || input != drawing {
            configuring = true
            drawing = input
            canvas.drawing = input
            past = []
            future = []
            configuring = false
            loaded = true
            report()
        }
    }

    // A page opens once. Later renders can bring a new stamp or preview and
    // must leave a live pan or zoom alone.
    var initialPosition: PaperPosition?
    var onPosition: ((PaperPosition) -> Void)?
    private var fullPage = false
    var position: PaperPosition? {
        guard lastSize.width > 1, lastSize.height > 1, canvas.zoomScale > 0 else { return nil }
        let center = CGPoint(x:(canvas.contentOffset.x + lastSize.width/2)/canvas.zoomScale,
                             y:(canvas.contentOffset.y + lastSize.height/2)/canvas.zoomScale)
        return PaperPosition(fullPage:fullPage,relativeZoom:canvas.zoomScale*InkPage.size.width/lastSize.width,
                             center:center)
    }

    var visiblePaper:CGRect {
        let page=CGRect(origin:.zero,size:InkPage.size)
        guard let position,position.valid,canvas.zoomScale>0 else {return page}
        let width=bounds.width/canvas.zoomScale,height=bounds.height/canvas.zoomScale
        let area=page.intersection(CGRect(x:position.center.x-width/2,y:position.center.y-height/2,
                                          width:width,height:height))
        return area.isEmpty ? page:area
    }

    func magnifyWritingArea()->PaperPosition? {
        guard loaded,!readOnly,let position,position.valid else {return nil}
        let area=visiblePaper
        let anchor=position.relativeZoom<=1.01 ? CGPoint(x:area.minX,y:area.minY):position.center
        jump(to:PaperPosition(fullPage:false,relativeZoom:max(2.5,position.relativeZoom*2),center:anchor))
        return position
    }

    func moveWritingArea(to point:CGPoint) {
        guard loaded,!readOnly,let position,point.x.isFinite,point.y.isFinite else {return}
        jump(to:PaperPosition(fullPage:false,relativeZoom:max(position.relativeZoom,2),center:point))
    }

    private func rememberPosition() {
        guard loaded, !readOnly, !configuring, tools?.surface === self, let position else { return }
        tools?.visiblePaper=visiblePaper
        onPosition?(position)
    }

    private func place(_ offset:CGPoint) {
        canvas.contentOffset = CGPoint(
            x:max(-canvas.contentInset.left, min(offset.x, canvas.contentSize.width-bounds.width)),
            y:max(-canvas.contentInset.top, min(offset.y, canvas.contentSize.height-bounds.height)))
        align()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        warning.frame = bounds.insetBy(dx:14,dy:12)
        guard lastSize != bounds.size else { return }
        let saved = position ?? initialPosition
        let previous = saved?.valid == true ? saved : nil
        lastSize = bounds.size
        configuring = true
        sheet.frame = bounds
        textLayer.frame=bounds
        canvas.frame = bounds
        let width = bounds.width/InkPage.size.width
        canvas.maximumZoomScale = max(4,width*5)
        canvas.minimumZoomScale = min(width,bounds.height/InkPage.size.height)
        canvas.pinchGestureRecognizer?.isEnabled = false
        fullPage = previous?.fullPage ?? false
        let requested = fullPage ? canvas.minimumZoomScale : width*(previous?.relativeZoom ?? 1)
        canvas.zoomScale = min(canvas.maximumZoomScale,max(canvas.minimumZoomScale,requested))
        configuring = false
        align()
        if let previous, !fullPage {
            place(CGPoint(x:previous.center.x*canvas.zoomScale-bounds.width/2,
                          y:previous.center.y*canvas.zoomScale-bounds.height/2))
        } else {
            place(CGPoint(x:-canvas.contentInset.left,y:-canvas.contentInset.top))
        }
        report()
    }

    // Let a one-finger pan turn into a pinch when the second finger lands.
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIPinchGestureRecognizer && other === canvas.panGestureRecognizer
    }

    // Keep the same paper point between the two fingers. A native canvas can
    // delay scaling until the very end of a centered pinch on iPad.
    @objc private func zoomPage(_ pinch: UIPinchGestureRecognizer) {
        let focus = pinch.location(in:self)
        switch pinch.state {
        case .began:
            pinchScale = canvas.zoomScale
            pinchAnchor = CGPoint(x:(focus.x+canvas.contentOffset.x)/pinchScale,
                                  y:(focus.y+canvas.contentOffset.y)/pinchScale)
        case .changed:
            zoom(to:pinchScale*pinch.scale, anchor:pinchAnchor, focus:focus)
        case .ended, .cancelled, .failed:
            align()
            report()
            rememberPosition()
        default: break
        }
    }

    private func zoom(to requested:CGFloat, anchor:CGPoint, focus:CGPoint) {
        fullPage = false
        let scale = min(canvas.maximumZoomScale,max(canvas.minimumZoomScale,requested))
        canvas.zoomScale = scale
        align()
        place(CGPoint(x:anchor.x*scale-focus.x,y:anchor.y*scale-focus.y))
    }

    func jump(to saved:PaperPosition) {
        guard saved.valid else { return }
        if saved.fullPage { fit(full:true); return }
        zoom(to:saved.relativeZoom*bounds.width/InkPage.size.width,
             anchor:saved.center,focus:CGPoint(x:bounds.midX,y:bounds.midY))
        report()
        rememberPosition()
    }

    func zoom(by factor:CGFloat) {
        let center = CGPoint(x:bounds.midX,y:bounds.midY)
        let anchor = CGPoint(x:(center.x+canvas.contentOffset.x)/canvas.zoomScale,
                             y:(center.y+canvas.contentOffset.y)/canvas.zoomScale)
        zoom(to:canvas.zoomScale*factor, anchor:anchor, focus:center)
        report()
        rememberPosition()
    }

    func fit(full:Bool) {
        fullPage = full
        canvas.setZoomScale(full ? canvas.minimumZoomScale : bounds.width/InkPage.size.width,animated:false)
        align()
        place(CGPoint(x:-canvas.contentInset.left,y:-canvas.contentInset.top))
        report()
        rememberPosition()
    }

    private func align() {
        guard !configuring, bounds.width > 0 else { return }
        let size = CGSize(width:InkPage.size.width*canvas.zoomScale,height:InkPage.size.height*canvas.zoomScale)
        let edges = UIEdgeInsets(top:max(0,(bounds.height-size.height)/2),left:max(0,(bounds.width-size.width)/2),
                                 bottom:0,right:0)
        if canvas.contentInset != edges { canvas.contentInset = edges }
        sheet.paperTransform = CGAffineTransform(translationX:-canvas.contentOffset.x,y:-canvas.contentOffset.y)
            .scaledBy(x:canvas.zoomScale,y:canvas.zoomScale)
        textLayer.paperTransform=sheet.paperTransform
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { align() }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { align() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { rememberPosition() }
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { rememberPosition() }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        let latest = canvasView.drawing
        guard loaded, !readOnly, !configuring, latest != drawing else { return }
        past.append(drawing)
        if past.count > 40 { past.removeFirst() }
        future.removeAll()
        drawing = latest
        onEdit?(latest)
        report()
    }

    func refine(_ shape:InkShape) {
        guard !readOnly, loaded else { return }
        guard let next = shape.applying(to:drawing) else {
            tools?.shapeUnavailable = true
            return
        }
        past.append(drawing)
        if past.count > 40 { past.removeFirst() }
        future.removeAll()
        replace(next)
    }
    func undo() {
        guard let previous = past.popLast() else { return }
        future.append(drawing)
        replace(previous)
    }
    func redo() {
        guard let next = future.popLast() else { return }
        past.append(drawing)
        replace(next)
    }
    private func replace(_ next: PKDrawing) {
        drawing = next
        canvas.drawing = next
        onEdit?(next)
        report()
    }
    private func report() {
        canvas.accessibilityValue=region.strokeCount(drawing.strokes.count)
        DispatchQueue.main.async { [weak self] in
            guard let self, let tools = self.tools, tools.surface === self else { return }
            tools.hasInk = !drawing.strokes.isEmpty
            tools.canUndo = !past.isEmpty
            tools.canRedo = !future.isEmpty
            tools.zoom = Int((canvas.zoomScale*100).rounded())
            tools.visiblePaper=visiblePaper
        }
    }
}

struct PencilCanvas: UIViewRepresentable {
    let page: InkPage
    let tools: InkTools
    var region=AccountPreferences.device()
    var labels:[SectionBlock]=[]
    var photos:[String:Data]=[:]
    var moving=false
    var highlight:CGRect?
    var position:PaperPosition?
    var remember:((PaperPosition)->Void)?
    var move:((SectionBlock)->Void)?
    let changed: (Data) -> Void

    func makeUIView(context:Context) -> PaperViewport {
        let view = PaperViewport(frame:.zero)
        view.initialPosition = position
        return view
    }
    func updateUIView(_ view:PaperViewport,context:Context) {
        view.highlight=highlight
        view.onPosition = remember
        view.onEdit = { drawing in changed(drawing.dataRepresentation()) }
        view.textLayer.labels=labels
        let keys=Set(labels.compactMap{$0.photoLink?.id}.filter{photos[$0] != nil})
        if Set(view.textLayer.images.keys) != keys {
            view.textLayer.images=photos.filter{keys.contains($0.key)}.compactMapValues{UIImage(data:$0)}
        }
        view.textLayer.moving=moving
        view.textLayer.move=move
        view.display(page,tools:tools,region:region)
    }
}
