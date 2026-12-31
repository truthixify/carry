import PencilKit
import UIKit

enum Paper: String, Codable, CaseIterable {
    case blank, ruled, grid, dots

    var title: String {
        switch self {
        case .blank: "Blank"
        case .ruled: "Ruled"
        case .grid: "Grid"
        case .dots: "Dotted"
        }
    }

    func paint(in context: CGContext) {
        let size = InkPage.size
        context.saveGState()
        context.setFillColor(UIColor(red:1,green:0.998,blue:0.982,alpha:1).cgColor)
        context.fill(CGRect(origin:.zero,size:size))
        let line = UIColor(red:0.77,green:0.83,blue:0.83,alpha:1).cgColor
        context.setStrokeColor(line)
        context.setLineWidth(0.65)
        switch self {
        case .blank: break
        case .ruled:
            for y in stride(from:CGFloat(72),through:size.height-24,by:32) {
                context.move(to:CGPoint(x:0,y:y))
                context.addLine(to:CGPoint(x:size.width,y:y))
            }
            context.strokePath()
            context.setStrokeColor(UIColor(red:0.88,green:0.7,blue:0.64,alpha:1).cgColor)
            context.move(to:CGPoint(x:60,y:0))
            context.addLine(to:CGPoint(x:60,y:size.height))
            context.strokePath()
        case .grid:
            for i in stride(from:CGFloat(24),to:size.height,by:24) {
                context.move(to:CGPoint(x:0,y:i))
                context.addLine(to:CGPoint(x:size.width,y:i))
                if i < size.width {
                    context.move(to:CGPoint(x:i,y:0))
                    context.addLine(to:CGPoint(x:i,y:size.height))
                }
            }
            context.strokePath()
        case .dots:
            context.setFillColor(UIColor(red:0.68,green:0.74,blue:0.71,alpha:1).cgColor)
            for y in stride(from:CGFloat(24),to:size.height,by:24) {
                for x in stride(from:CGFloat(24),to:size.width,by:24) {
                    context.fillEllipse(in:CGRect(x:x-1,y:y-1,width:2,height:2))
                }
            }
        }
        context.restoreGState()
    }
}

// View state belongs to this device. Store the visible center in paper points
// and the zoom relative to the available width, independent of screen scale.
struct PaperPosition: Codable, Equatable {
    let fullPage: Bool
    let relativeZoom: CGFloat
    let center: CGPoint

    var valid: Bool {
        relativeZoom.isFinite && relativeZoom>0 && center.x.isFinite && center.y.isFinite
    }
}

struct InkPage: Codable, Equatable, Identifiable {
    static let size = CGSize(width:768,height:1024)
    var id = newID()
    var stamp = newID()
    var format = "pencilkit-1"
    var rank: Double = 0
    var label = ""
    var paper = Paper.ruled
    var removed = false
    var drawing = PKDrawing().dataRepresentation()
    var preview = Data()

    var title: String { label.isEmpty ? "Handwritten page" : label }

    func duplicate() -> InkPage {
        var copy = self
        copy.id = newID()
        copy.stamp = newID()
        copy.removed = false
        return copy
    }

    func render(scale:CGFloat = 1.5, guides:Bool = true) throws -> UIImage {
        guard format == "pencilkit-1" else { throw CarryIssue.ink }
        let drawing = try PKDrawing(data:drawing)
        let area = CGRect(origin:.zero,size:Self.size)
        let options = UIGraphicsImageRendererFormat()
        options.scale = scale
        options.opaque = true
        let renderer = UIGraphicsImageRenderer(size:Self.size,format:options)
        var rendered: UIImage?
        UITraitCollection(userInterfaceStyle:.light).performAsCurrent {
            rendered = renderer.image { frame in
                if guides { paper.paint(in:frame.cgContext) }
                else { frame.cgContext.setFillColor(UIColor.white.cgColor); frame.cgContext.fill(area) }
                drawing.image(from:area,scale:scale).draw(in:area)
            }
        }
        guard let rendered else { throw CarryIssue.ink }
        return rendered
    }

    func portable() throws -> Data {
        guard let png = try render().pngData() else { throw CarryIssue.ink }
        return png
    }
}

// Serial rendering keeps a cold start with many unfinished pages off the main thread.
actor InkRenderer {
    static let shared = InkRenderer()
    func preview(_ page:InkPage) throws -> Data {
        try Task.checkCancellation()
        do { return try page.portable() }
        catch { throw CarryIssue.ink }
    }
}

extension Notebook {
    // Pending sheets override only their own IDs. Accepted work on every
    // other sheet remains visible when the workspace refreshes.
    var pages: [InkPage] {
        Self.mergedSheets(saved:current,local:local)
    }
    static func mergedSheets(saved:Note?,local:Draft?)->[InkPage] {
        var all = [String:InkPage]()
        if let saved,local==nil || (local?.id==saved.id && local?.write.space==saved.space) {
            for page in saved.pages ?? [] {all[page.id]=page}
        }
        for page in local?.write.pages ?? [] { all[page.id] = page }
        return all.values.sorted { $0.rank == $1.rank ? $0.id < $1.id : $0.rank < $1.rank }
    }
    var visiblePages: [InkPage] { pages.filter { !$0.removed } }
    var newSheet:InkPage {
        InkPage(paper:preferredPaper ?? .ruled)
    }
    var readingPage:String? {
        guard let selected else {return nil}
        if let last=readingPages?[selected],visiblePages.contains(where:{$0.id==last}) {return last}
        return activePage?.id
    }
    mutating func rememberReading(_ id:String) {
        guard let selected,visiblePages.contains(where:{$0.id==id}) else {return}
        if readingPages==nil {readingPages=[:]}
        readingPages?[selected]=id
    }

    var activePage: InkPage? {
        let sheets = visiblePages
        return sheets.first { $0.id == pageSelection?[selected ?? ""] } ?? sheets.first
    }
    var paperPosition: PaperPosition? {
        guard let selected, let page = activePage else { return nil }
        return paperPositions?[selected]?[page.id]
    }

    @discardableResult
    mutating func rememberPaper(_ position:PaperPosition, note:String, page:String) -> Bool {
        guard position.valid, selected == note, activePage?.id == page,
              paperPositions?[note]?[page] != position else { return false }
        if paperPositions == nil { paperPositions = [:] }
        paperPositions?[note,default:[:]][page] = position
        return true
    }

    mutating func focusPage(_ page: InkPage?) {
        guard let selected else { return }
        if pageSelection == nil { pageSelection = [:] }
        pageSelection?[selected] = page?.id
    }
    mutating func setWriting(_ value: Bool) {
        guard let selected else { return }
        if writing == nil { writing = [:] }
        writing?[selected] = value
    }

    mutating func put(_ page: InkPage, focus:Bool = true) {
        guard let selected, canEdit else { return }
        edit()
        guard let index = drafts.firstIndex(where:{$0.id == selected}) else { return }
        var changes = drafts[index].write.pages ?? []
        changes.removeAll { $0.id == page.id }
        changes.append(page)
        drafts[index].write.pages = changes
        if page.removed {
            paperPositions?[selected]?[page.id] = nil
            if readingPages?[selected]==page.id {readingPages?[selected]=nil}
            bookmarks?[selected]?.removeAll { $0.page == page.id }
        }
        let visible=visiblePages.map(\.id)
        drafts[index].visibleSheetIDs=visible
        if focus { focusPage(page.removed ? visiblePages.first : page) }
    }

    mutating func receivePreview(note:String, page:String, stamp:String, data:Data) -> Bool {
        guard let draft = drafts.firstIndex(where:{$0.id == note}),
              let sheet = drafts[draft].write.pages?.firstIndex(where:{$0.id == page && $0.stamp == stamp && $0.preview.isEmpty})
        else { return false }
        drafts[draft].write.pages?[sheet].preview = data
        return true
    }

    mutating func copyLocalNote(from source:Notebook) {
        add(title:source.title,text:source.text)
        var pages:[String:String]=[:]
        for page in source.visiblePages {
            let copy = page.duplicate()
            pages[page.id]=copy.id
            put(copy,focus:page.id == source.activePage?.id)
        }
        if source.local?.write.blocks != nil {
            updateSections(source.visibleSections.copiedSections(pages:pages,guest:true),command:"insert")
            drafts[0].undo=nil
        }
        if let note = source.selected, let active = source.writing?[note] { setWriting(active) }
    }
}
