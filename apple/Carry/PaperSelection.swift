import PencilKit
import SwiftUI

struct PaperGroup {
    let ink:PKDrawing
    let labels:[SectionBlock]
    var bounds:CGRect {labels.reduce(ink.strokes.isEmpty ? CGRect.null:ink.bounds){$0.union($1.paperFrame)}}
    var count:Int {ink.strokes.count+labels.count}
    func placing(on page:String,copy:Bool=false,shift:CGSize = .zero,factor:CGFloat=1,turns:Int=0)throws->PaperGroup {
        let origin=bounds
        guard count>0,origin.isFiniteRect,factor>0 else {throw CarryIssue.ink}
        let matrix=CGAffineTransform(translationX:origin.midX+shift.width,y:origin.midY+shift.height)
            .rotated(by:CGFloat(turns)*CGFloat.pi/2).scaledBy(x:factor,y:factor)
            .translatedBy(x:-origin.midX,y:-origin.midY)
        var moved=ink
        moved.transform(using:matrix)
        let area=CGRect(origin:.zero,size:InkPage.size)
        if !moved.strokes.isEmpty && !area.insetBy(dx:-0.5,dy:-0.5).contains(moved.bounds) {throw CarryIssue.ink}
        let objects=try labels.map { item -> SectionBlock in
            let box=item.paperFrame.applying(matrix)
            let frame=CGRect(x:box.minX.rounded(),y:box.minY.rounded(),width:box.width.rounded(),height:box.height.rounded())
            let minimum:CGFloat=item.photoLink == nil ? 1:28
            guard frame.isFiniteRect,area.contains(frame),min(frame.width,frame.height)>=minimum else {throw CarryIssue.ink}
            var result=item
            if copy {result["id"] = .string(newID())}
            result["page"] = .string(page)
            result["x"] = .int(Int(frame.minX))
            result["y"] = .int(Int(frame.minY))
            result["width"] = .int(Int(frame.width))
            result["height"] = .int(Int(frame.height))
            if turns != 0 {result["paperTurns"] = .int((item.paperTurns+turns+4)%4)}
            if factor != 1 && item.kind=="sticker" {result["paperSize"] = .int(Int(min(96,max(8,item.paperSize*factor)).rounded()))}
            return result
        }
        return PaperGroup(ink:moved,labels:objects)
    }
}

private extension CGRect {
    var isFiniteRect:Bool {!isEmpty && !isNull && minX.isFinite && minY.isFinite && width.isFinite && height.isFinite}
}

struct PaperArrangement:Identifiable {
    var id:String {page.stamp}
    enum Layer {case preserve,front,back}
    let owner:String
    let note:String
    var pages:[InkPage]
    var sections:[SectionBlock]
    private(set) var active:Int
    private(set) var drawing:PKDrawing
    private(set) var selection=IndexSet()
    private(set) var objects=Set<String>()
    private(set) var clipboard:PaperGroup?
    private(set) var cut=false
    var page:InkPage {pages[active]}
    var group:PaperGroup {
        PaperGroup(ink:PKDrawing(strokes:selection.map{drawing.strokes[$0]}),
                   labels:sections.filter{objects.contains($0.key)})
    }

    init(from book:Notebook)throws {
        guard let id=book.selected,let page=book.activePage,
              let index=book.visiblePages.firstIndex(where:{$0.id==page.id}),page.format=="pencilkit-1" else {throw CarryIssue.ink}
        owner=book.owner
        note=id
        pages=book.visiblePages
        sections=book.sections
        active=index
        drawing=try PKDrawing(data:page.drawing)
    }
    mutating func open(_ index:Int)throws {
        guard pages.indices.contains(index),pages[index].format=="pencilkit-1" else {throw CarryIssue.ink}
        let value=try PKDrawing(data:pages[index].drawing)
        drawing=value
        active=index
        selection=[]
        objects=[]
    }
    mutating func select(_ rect:CGRect,includeInk:Bool=true,includeLabels:Bool=true) {
        selection=includeInk ? IndexSet(drawing.strokes.indices.filter{rect.intersects(drawing.strokes[$0].renderBounds)}) : []
        objects=includeLabels ? Set(sections.labels(on:page.id).filter{rect.intersects($0.paperFrame)}.map(\.key)) : []
    }
    // Indexes always refer to one version of one drawing. A page change
    // while the chooser is open must not select different strokes.
    mutating func selectItems(from source:PaperArrangement,ink:IndexSet,labels:Set<String>)throws {
        let indices=drawing.strokes.indices
        guard note==source.note,owner==source.owner,page.id==source.page.id,page.stamp==source.page.stamp,
              sections.labels(on:page.id)==source.sections.labels(on:source.page.id),
              ink.allSatisfy(indices.contains),
              labels.isSubset(of:sections.labels(on:page.id).map(\.key)) else {throw CarryIssue.unconfirmed}
        selection=ink
        objects=labels
    }
    private mutating func setDrawing(_ next:PKDrawing) throws {
        let bytes=next.dataRepresentation()
        guard bytes.count<=4_500_000 else {throw CarryIssue.ink}
        drawing=next
        pages[active].drawing=bytes
        pages[active].preview=Data()
        pages[active].stamp=newID()
    }
    mutating func arrange(shift:CGSize = .zero,factor:CGFloat=1,turns:Int=0,order:Layer = .preserve)throws {
        let moved=try group.placing(on:page.id,shift:shift,factor:factor,turns:turns)
        if !selection.isEmpty {
            var strokes=drawing.strokes
            switch order {
            case .preserve:
                for (i,item) in zip(selection,moved.ink.strokes) {strokes[i]=item}
            case .back,.front:
                strokes=strokes.indices.filter{!selection.contains($0)}.map{strokes[$0]}
                let first=order == .front ? strokes.count:0
                strokes.insert(contentsOf:moved.ink.strokes,at:first)
                selection=IndexSet(integersIn:first..<(first+moved.ink.strokes.count))
            }
            try setDrawing(PKDrawing(strokes:strokes))
        }
        let labels=Dictionary(uniqueKeysWithValues:moved.labels.map{($0.key,$0)})
        guard !labels.isEmpty else {return}
        let slots=sections.indices.filter { sections[$0]["page"] == .string(page.id) &&
            (sections[$0].kind=="sticker" || sections[$0].photoLink != nil) }
        let ordered=slots.map{sections[$0]}.filter{!objects.contains($0.key)}
        switch order {
        case .preserve:
            sections=sections.map{labels[$0.key] ?? $0}
        case .front,.back:
            let rows=order == .front ? ordered+moved.labels:moved.labels+ordered
            for (index,item) in zip(slots,rows) {sections[index]=item}
        }
    }
    mutating func copy(cutting:Bool=false)throws {
        guard !cut,group.count>0 else {throw CarryIssue.ink}
        clipboard=group
        if cutting {
            let remaining=drawing.strokes.indices.filter{!selection.contains($0)}.map{drawing.strokes[$0]}
            if !selection.isEmpty {try setDrawing(PKDrawing(strokes:remaining))}
            sections.removeAll{objects.contains($0.key)}
            objects=[]
            selection=[]
            cut=true
        }
    }
    mutating func paste()throws {
        guard let clipboard,sections.count+clipboard.labels.count<=500 else {throw CarryIssue.ink}
        let next=try clipboard.placing(on:page.id,copy:!cut)
        let count=drawing.strokes.count
        if !next.ink.strokes.isEmpty {try setDrawing(PKDrawing(strokes:drawing.strokes+next.ink.strokes))}
        selection=IndexSet(integersIn:count..<(count+next.ink.strokes.count))
        sections+=next.labels
        objects=Set(next.labels.map(\.key))
        if cut {self.clipboard=nil}
        cut=false
    }
}

extension Notebook {
    // A mixed edit commits as one protected notebook write. Late previews
    // may arrive, but a competing edit invalidates the entire proposal.
    mutating func apply(_ change:PaperArrangement,from base:PaperArrangement)throws {
        guard owner==change.owner,selected==change.note,canEdit,base.note==selected,base.owner==owner,
              !change.cut,sections==base.sections,
              visiblePages.map(\.stamp)==base.pages.map(\.stamp),visiblePages.map(\.id)==change.pages.map(\.id),
              base.pages.map(\.id)==change.pages.map(\.id),change.sections.count<=500 else {throw CarryIssue.unconfirmed}
        for (before,after) in zip(base.pages,change.pages) where before.stamp != after.stamp {
            put(after,focus:false)
        }
        if sections != change.sections {updateSections(change.sections,command:"move")}
        focusPage(change.page)
    }
}
