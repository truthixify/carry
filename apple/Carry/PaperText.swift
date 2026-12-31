import UIKit

extension Dictionary where Key==String,Value==Carry.Value {
    var paperFrame:CGRect {
        CGRect(x:self["x"]?.integer ?? 0,y:self["y"]?.integer ?? 0,
               width:self["width"]?.integer ?? 320,height:self["height"]?.integer ?? 72)
    }
    var photoLink:SourceReference? {
        guard self["page"]?.string != nil,self["mime"]?.string?.hasPrefix("image/")==true else {return nil}
        return sourceReference
    }
    var paperTurns:Int { Swift.max(0,(self["paperTurns"]?.integer ?? 0)%4) }
    var paperSize:CGFloat {CGFloat(Swift.min(96,Swift.max(8,self["paperSize"]?.integer ?? 20)))}
    private var paperWords:NSAttributedString {
        let paragraph=NSMutableParagraphStyle()
        paragraph.alignment = .natural
        paragraph.lineBreakMode = .byWordWrapping
        return NSAttributedString(string:bodyText,attributes:[
            .font:UIFont.systemFont(ofSize:paperSize,weight:.medium),
            .foregroundColor:UIColor(red:0.1,green:0.18,blue:0.15,alpha:1),
            .paragraphStyle:paragraph
        ])
    }
    private static var paperOptions:NSStringDrawingOptions {[.usesLineFragmentOrigin,.usesFontLeading]}
    // Measure with the same font, wrapping and writing direction as the
    // canvas and PDF. A quarter turn swaps the physical axes of the box.
    private func textExtent(width:CGFloat)->CGSize {
        let rect=paperWords.boundingRect(with:CGSize(width:width,height:.greatestFiniteMagnitude),
                                        options:Self.paperOptions,context:nil)
        return CGSize(width:ceil(rect.width),height:ceil(rect.height))
    }
    var needsPaperFit:Bool {
        guard kind=="sticker",!bodyText.isEmpty else {return false}
        let frame=paperFrame,odd=paperTurns%2==1
        guard CGRect(origin:.zero,size:InkPage.size).contains(frame) else {return true}
        let width=odd ? frame.height:frame.width
        let measured=textExtent(width:width)
        return measured.width>width || measured.height>(odd ? frame.width:frame.height)
    }
    // Editing an existing box only changes its geometry on an explicit fit.
    func fittingPaperText()->Self? {
        guard kind=="sticker",bodyText.utf16.count<=16_000 else {return nil}
        let frame=paperFrame,odd=paperTurns%2==1
        let page=InkPage.size
        let width=odd ? frame.height:frame.width,height=odd ? frame.width:frame.height
        let limit=odd ? page.height:page.width
        for candidate in [width,Swift.max(width,320),Swift.max(width,608),limit] {
            guard candidate>0,candidate<=limit else {continue}
            let extent=textExtent(width:candidate)
            // Use a wider box on long paragraphs before filling the sheet.
            if candidate<608,extent.height>Swift.max(height,216) {continue}
            let depth=Swift.max(height,extent.height)
            let w=odd ? depth:candidate,h=odd ? candidate:depth
            guard extent.width<=candidate,w<=page.width,h<=page.height else {continue}
            let x=Swift.max(0,Swift.min(frame.minX,page.width-w))
            let y=Swift.max(0,Swift.min(frame.minY,page.height-h))
            return setting("width",.int(Int(w))).setting("height",.int(Int(h)))
                .setting("x",.int(Int(x))).setting("y",.int(Int(y)))
        }
        return nil
    }
    static func paperText(_ text:String,page:String,among labels:[Self])->Self? {
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        let original=block("sticker",text:text).setting("page",.string(page))
            .setting("x",.int(80)).setting("y",.int(90))
            .setting("width",.int(320)).setting("height",.int(72))
        guard let fitted=original.fittingPaperText() else {return nil}
        let occupied=labels.labels(on:page).map(\.paperFrame)
        var rect=fitted.paperFrame
        for top in [rect.minY]+occupied.map({$0.maxY+4}).sorted() {
            rect.origin.y=top
            if rect.maxY<=InkPage.size.height,!occupied.contains(where:{$0.intersects(rect)}) {
                return fitted.setting("y",.int(Int(top)))
            }
        }
        // A full-page photograph can intentionally have text on top.
        return fitted
    }
    func paintLabel(at frame:CGRect,images:[String:UIImage]=[:]) {
        guard let context=UIGraphicsGetCurrentContext() else {return}
        let turns=paperTurns
        context.saveGState()
        defer {context.restoreGState()}
        context.clip(to:frame)
        context.translateBy(x:frame.midX,y:frame.midY)
        context.rotate(by:CGFloat(turns)*CGFloat.pi/2)
        let w=turns%2==0 ? frame.width:frame.height
        let h=turns%2==0 ? frame.height:frame.width
        let box=CGRect(x:-w/2,y:-h/2,width:w,height:h)
        if let ref=photoLink {
            if let image=images[ref.id] {
                let ratio=Swift.min(box.width/image.size.width,box.height/image.size.height)
                let size=CGSize(width:image.size.width*ratio,height:image.size.height*ratio)
                image.draw(in:CGRect(x:box.midX-size.width/2,y:box.midY-size.height/2,width:size.width,height:size.height))
            } else {
                UIColor.secondarySystemBackground.setFill()
                UIRectFill(box)
                (("Preview unavailable · "+ref.name) as NSString).draw(in:box.insetBy(dx:4,dy:4),
                    withAttributes:[.font:UIFont.systemFont(ofSize:15),.foregroundColor:UIColor.secondaryLabel])
            }
            return
        }
        paperWords.draw(with:box,options:Self.paperOptions,context:nil)
    }
}

extension Array where Element==SectionBlock {
    func labels(on page:String) -> [SectionBlock] {
        filter { ($0.kind=="sticker" || $0.photoLink != nil) && $0["page"] == .string(page) }
    }
}

// The overlay and the guides use the same page-to-viewport transform.
// Only the explicit move mode can intercept touches over the text.
final class PaperTextLayer:UIView {
    var images:[String:UIImage]=[:] {didSet {setNeedsDisplay()}}
    var labels:[SectionBlock]=[] {didSet {if oldValue != labels {setNeedsDisplay()} }}
    var moving=false {didSet {if oldValue != moving {setNeedsDisplay()} }}
    var paperTransform=CGAffineTransform.identity {didSet {if oldValue != paperTransform {setNeedsDisplay()} }}
    var move:((SectionBlock)->Void)?
    private var drag:SectionBlock?
    private var origin=CGPoint.zero
    override init(frame:CGRect) {
        super.init(frame:frame)
        backgroundColor = .clear
        isOpaque=false
        contentMode = .redraw
        addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(pan(_:))))
    }
    required init?(coder:NSCoder) {fatalError("Programmatic view")}
    private func item(_ point:CGPoint) -> SectionBlock? {
        let p=point.applying(paperTransform.inverted())
        return labels.last { $0.paperFrame.insetBy(dx:-4,dy:-4).contains(p) }
    }
    override func point(inside point:CGPoint,with event:UIEvent?) -> Bool {
        moving && item(point) != nil
    }
    @objc private func pan(_ gesture:UIPanGestureRecognizer) {
        let delta=gesture.translation(in:self)
        if gesture.state == .began {
            let p=gesture.location(in:self)
            drag=item(CGPoint(x:p.x-delta.x,y:p.y-delta.y))
            origin=drag?.paperFrame.origin ?? .zero
        }
        guard let label=drag else {return}
        if gesture.state == .changed || gesture.state == .ended {
            let frame=label.paperFrame
            let x=min(InkPage.size.width-frame.width,max(0,origin.x+delta.x/paperTransform.a))
            let y=min(InkPage.size.height-frame.height,max(0,origin.y+delta.y/paperTransform.d))
            drag=label.setting("x",.int(Int(x.rounded()))).setting("y",.int(Int(y.rounded())))
        }
        if gesture.state == .ended,let change=drag {move?(change);drag=nil}
        if gesture.state == .cancelled || gesture.state == .failed {drag=nil}
        setNeedsDisplay()
    }
    override func draw(_ rect:CGRect) {
        guard let context=UIGraphicsGetCurrentContext() else {return}
        context.concatenate(paperTransform)
        for item in labels {
            let current=(drag?.key==item.key ? drag : nil) ?? item
            let frame=current.paperFrame
            if moving {
                context.setStrokeColor(UIColor.systemGreen.cgColor)
                context.setLineDash(phase:0,lengths:[6,4])
                context.stroke(frame.insetBy(dx:-3,dy:-3))
            }
            current.paintLabel(at:frame,images:images)
        }
    }
}
