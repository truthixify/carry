import UIKit

// The note can reflow when the source opens, the window changes width or the
// reader increases the type size. A contentOffset in points won't survive it.
struct ReadingLine:Codable,Equatable {
    let offset:Int
    let fraction:CGFloat
    let showsSelection:Bool

    func valid(in text:String)->Bool {
        guard offset>=0,offset<=text.utf16.count,(-1...1).contains(fraction) else {return false}
        if offset==text.utf16.count {return true}
        return (text as NSString).rangeOfComposedCharacterSequence(at:offset).location==offset
    }
}

struct ReadingPosition:Codable,Equatable {
    let owner,space,block,digest:String
    let selection:Selection
    let line:ReadingLine
}

extension Notebook {
    var readingLine:ReadingLine? {
        guard let selected,let position=readingPositions?[selected],position.owner==owner,
              position.space==destination(of:selected),
              position.block==(local?.write.block ?? current?.textBlock()?.id),
              position.selection==selection,position.line.valid(in:text),
              position.digest==Data(text.utf8).sha256 else {return nil}
        return position.line
    }

    mutating func rememberLine(_ line:ReadingLine) {
        guard let selected,let space=destination(of:selected),
              let block=local?.write.block ?? current?.textBlock()?.id,
              line.valid(in:text) else {return}
        let place=ReadingPosition(owner:owner,space:space,block:block,
            digest:Data(text.utf8).sha256,selection:selection,line:line)
        if readingPositions==nil {readingPositions=[:]}
        readingPositions?[selected]=place
    }
}

// Keep a reading position independently of the insertion point. A student
// can leave the cursor at the end and scroll up to check an earlier example.
final class ParagraphViewport:UITextView {
    private var position:ReadingLine?
    private var lastSize:CGSize = .zero
    private var lastFont:UIContentSizeCategory?
    private var applying=false
    private var saveTask:Task<Void,Never>?
    var onRest:((ReadingLine)->Void)?

    func load(_ body:String,selection:Selection,at line:ReadingLine?) {
        saveTask?.cancel()
        applying=true
        text=body
        selectedRange=selection.range(in:body)
        position=line
        lastSize = .zero
        applying=false
        setNeedsLayout()
    }

    func cursorMoved() {
        if !applying {position=nil}
    }

    override func layoutSubviews() {
        let previous=applying
        applying=true
        defer {applying=previous}
        super.layoutSubviews()
        guard !previous,bounds.width>1,bounds.height>1,markedTextRange==nil,
              lastSize != bounds.size || lastFont != traitCollection.preferredContentSizeCategory else {return}
        lastSize=bounds.size
        lastFont=traitCollection.preferredContentSizeCategory
        guard !isDragging,!isDecelerating,!text.isEmpty else {return}
        if let line=position,line.valid(in:text),
           let point=self.position(from:beginningOfDocument,offset:line.offset) {
            relocate(to:line.offset)
            let rect=caretRect(for:point)
            if rect.height>0 {show(top:rect.minY+line.fraction*rect.height)}
        }
        guard position?.showsSelection != false,let range=selectedTextRange else {return}
        let visible=bounds.inset(by:adjustedContentInset)
        func selectionBounds()->CGRect {
            let start=caretRect(for:range.start),full=start.union(caretRect(for:range.end))
            return full.height>visible.height ? start:full
        }
        let before=selectionBounds()
        guard before.minY<visible.minY || before.maxY>visible.maxY else {return}
        relocate(to:selectedRange.location)
        let area=selectionBounds()
        show(top:before.minY<visible.minY ? area.minY:area.maxY-visible.height)
    }

    private func relocate(to index:Int) {
        // A viewport may have only an estimated offset after text reflows.
        // Ask TextKit to lay out the target fragment first.
        guard let layout=textLayoutManager,let content=layout.textContentManager,
              let anchor=content.location(content.documentRange.location,offsetBy:index) else {return}
        let viewport=layout.textViewportLayoutController
        _=viewport.relocateViewport(to:anchor)
        viewport.layoutViewport()
    }

    private func show(top y:CGFloat) {
        // During a width change contentSize can still describe the wider
        // layout. Only consult the end if that would clamp the new line.
        let floor = -adjustedContentInset.top
        let height=y+bounds.height>contentSize.height
            ? caretRect(for:endOfDocument).maxY+textContainerInset.bottom
            : contentSize.height
        let ceiling=max(floor,height+adjustedContentInset.bottom-bounds.height)
        contentOffset.y=min(ceiling,max(floor,y+floor))
    }

    var visibleLine:ReadingLine? {
        guard bounds.width>1,bounds.height>1,!text.isEmpty,markedTextRange==nil,
              let range=selectedTextRange else {return nil}
        let y=contentOffset.y+adjustedContentInset.top
        let probe=CGPoint(x:bounds.midX,y:y+0.5)
        guard let point=closestPosition(to:probe) else {return nil}
        let rect=caretRect(for:point)
        let offset=offset(from:beginningOfDocument,to:point)
        guard rect.height>0 else {return nil}
        let line=ReadingLine(offset:offset,fraction:min(1,max(-1,(y-rect.minY)/rect.height)),
                             showsSelection:bounds.intersects(caretRect(for:range.start)))
        return line.valid(in:text) ? line:nil
    }

    func didScroll() {
        guard !applying,bounds.size==lastSize,lastSize != .zero,!isDragging,!isDecelerating else {return}
        // Keyboard and accessibility scrolling need not end in a drag callback.
        saveTask?.cancel()
        saveTask=Task { [weak self] in
            do {try await Task.sleep(for:.milliseconds(220))} catch {return}
            self?.settle()
        }
    }

    func settle() {
        saveTask?.cancel()
        saveTask=nil
        guard !applying,bounds.size==lastSize,let visible=visibleLine else {return}
        position=visible
        onRest?(visible)
    }
}
