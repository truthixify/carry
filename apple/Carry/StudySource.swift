import SwiftUI
import PDFKit
import PencilKit

struct StudySource:Codable,Equatable,Identifiable {
    let file:String
    let revision:String
    let digest:String
    let name:String
    let space:String
    let local:DeviceInbox.Item?
    var id:String {space+"@"+file+"@"+revision+"@"+digest}

    init(_ item:DeviceInbox.Item,space:String) {
        local=item;file=item.id;revision="local";digest=item.sha256;name=item.name;self.space=space
    }
    init(_ reference:FileInfo) {
        local=nil;file=reference.file;revision=reference.revision;digest=reference.digest;name=reference.name;space=reference.space
    }
    func permitted(in book:Notebook)->Bool {
        guard space==book.studyScope else {return false}
        if let local {return local.id==file && local.sha256==digest && local.ext=="pdf"}
        return book.account?.library?.files?.contains{$0.space==space && $0.file==file && $0.kind=="pdf" && $0.provider=="local"}==true
    }
    func cache(in folder:URL)->URL {
        folder.appending(path:Data(id.utf8).sha256+".pdf")
    }
    func verify(_ data:Data) throws ->Data {
        guard !data.isEmpty,data.count<=PickedSource.limit,data.sha256==digest else {throw CarryIssue.unconfirmed}
        return data
    }
}

struct StudyPane:Codable,Equatable {
    var visible=false
    private var inspecting:Bool?
    var inspectorOpen:Bool {
        get {inspecting==true}
        set {inspecting=newValue ? true:nil}
    }
    var leading=false
    var fraction=0.46
    // Saved per scene and project. A different PDF or revision always opens
    // in reading mode. Query text, selections and finger input stay transient.
    var source:StudySource? {
        didSet {
            if oldValue?.id != source?.id {
                toolName=nil
                thumbnails=nil
                findBar=nil
            }
        }
    }
    private var toolName:String?
    private var thumbnails:Bool?
    private var findBar:Bool?
    var activeTool:StudyTool {
        get {toolName.flatMap(StudyTool.init(rawValue:)) ?? .read}
        set {toolName=newValue == .read ? nil:newValue.rawValue}
    }
    var showPages:Bool {
        get {thumbnails==true}
        set {thumbnails=newValue ? true:nil}
    }
    var showFind:Bool {
        get {findBar==true}
        set {findBar=newValue ? true:nil}
    }
    var page=0
    var zoom=1.0
    var x=0.5,y=0.5
    init() {}
    mutating func move(_ index:Int) {page=max(0,index);zoom=1;x=0.5;y=0.5}
}
struct StudyMark:Codable,Equatable {
    let fingerprint:String
    let bounds:CGRect
    let rotation:Int
    var ink=Data()
    var caption=""
    var regions:[StudyQuote]=[]
    var empty:Bool {ink.isEmpty && caption.isEmpty && regions.isEmpty}
}
struct StudyQuote:Codable,Equatable,Identifiable {
    var id=newID()
    var region:CGRect
    var text:String
}
struct StudyCitation:Codable,Equatable {
    let note:String
    let source:StudySource
    let page:Int
    let fingerprint:String
    let area:CGRect
}
struct StudyBook:Codable {
    var citations:[String:StudyCitation]=[:]
    var panes:[String:StudyPane]=[:]
    var visited:[String:StudySource]?
    var marks:[String:[Int:StudyMark]]=[:]
}

extension Notebook {
    var studyScope:String? {
        if account==nil {return "guest"}
        guard let selected,let space=destination(of:selected),account?.spaces.contains(where:{$0.id==space})==true else {return nil}
        return space
    }
    var studyPane:StudyPane {
        guard let scope=studyScope,let pane=study?.panes[scope] else {return StudyPane()}
        guard pane.source?.permitted(in:self) != false else {return StudyPane()}
        return pane
    }
    mutating func changePane(_ pane:StudyPane) {
        guard let scope=studyScope,pane.source?.permitted(in:self) != false else {return}
        if study==nil {study=StudyBook()}
        study?.panes[scope]=pane
        if let source=pane.source,source.local==nil {
            if study?.visited==nil {study?.visited=[:]}
            study?.visited?[source.id]=source
        }
    }
    mutating func changeMark(_ mark:StudyMark,on source:StudySource,page:Int) {
        guard source.permitted(in:self),studyPane.source==source,page>=0 else {return}
        var records=study?.marks[source.id] ?? [:]
        records[page]=mark.empty ? nil:mark
        study?.marks[source.id]=records.isEmpty ? nil:records
    }
}

struct StudyDocument {
    let pdf:PDFDocument
    let source:StudySource
    let original:Data

    init(data:Data,source:StudySource) throws {
        original=try source.verify(data)
        guard let pdf=PDFDocument(data:data),!pdf.isLocked,pdf.pageCount>0 else {throw PickedSource.Problem.unreadable}
        self.pdf=pdf;self.source=source
    }
    func page(_ index:Int)->StudyLeaf? {
        guard index>=0,index<pdf.pageCount,let item=pdf.page(at:index) else {return nil}
        return StudyLeaf(page:item,index:index)
    }
    func flattened(_ marks:[Int:StudyMark]) throws ->Data {
        guard let first=page(0),marks.keys.allSatisfy({$0>=0 && $0<pdf.pageCount}) else {throw CarryIssue.unconfirmed}
        var failure:Error?
        let data=UIGraphicsPDFRenderer(bounds:first.rect).pdfData {renderer in
            for number in 0..<pdf.pageCount {
                autoreleasepool {
                    guard !Task.isCancelled,let leaf=page(number) else {failure=CarryIssue.unconfirmed;return}
                    // Leave the source page unobscured, even when a margin note wraps.
                    let caption=marks[number]?.caption ?? ""
                    let label=NSAttributedString(string:caption,attributes:[.font:UIFont.systemFont(ofSize:16),.foregroundColor:UIColor.black])
                    var output=leaf.rect
                    if !caption.isEmpty {
                        output.size.width=max(280,output.width)
                        let size=CGSize(width:output.width-56,height:CGFloat.greatestFiniteMagnitude)
                        output.size.height+=ceil(label.boundingRect(with:size,options:.usesLineFragmentOrigin,context:nil).height)+48
                    }
                    renderer.beginPage(withBounds:output,pageInfo:[:])
                    leaf.paint(in:renderer.cgContext)
                    guard let mark=marks[number] else {return}
                    guard mark.fingerprint==leaf.fingerprint,mark.bounds==leaf.bounds,mark.rotation==leaf.rotation
                    else {failure=CarryIssue.unconfirmed;return}
                    leaf.paintRegions(mark.regions)
                    if !mark.ink.isEmpty {
                        guard let drawing=try? PKDrawing(data:mark.ink) else {failure=CarryIssue.ink;return}
                        drawing.image(from:leaf.rect,scale:2).draw(in:leaf.rect)
                    }
                    if !caption.isEmpty {
                        let band=CGRect(x:18,y:leaf.rect.height+12,width:output.width-36,height:output.height-leaf.rect.height-24)
                        UIColor.systemYellow.withAlphaComponent(0.9).setFill()
                        UIBezierPath(roundedRect:band,cornerRadius:7).fill()
                        label.draw(with:band.insetBy(dx:10,dy:10),options:.usesLineFragmentOrigin,context:nil)
                    }
                }
                if failure != nil {break}
            }
        }
        if let failure {throw failure}
        return data
    }
    // A repeated page can only be reassigned deliberately. Never use the nearest page number.
    func uniqueIndex(for fingerprint:String)->Int? {
        var match:Int?
        for index in 0..<pdf.pageCount where page(index)?.fingerprint==fingerprint {
            guard match==nil else {return nil}
            match=index
        }
        return match
    }
}

struct StudyLeaf {
    let page:PDFPage
    let index:Int
    let rect:CGRect
    let bounds:CGRect
    let rotation:Int
    let mapping:CGAffineTransform
    init?(page:PDFPage,index:Int) {
        guard let cg=page.pageRef else {return nil}
        self.page=page;self.index=index
        let crop=cg.getBoxRect(.cropBox)
        guard crop.width>0,crop.height>0,crop.width.isFinite,crop.height.isFinite else {return nil}
        bounds=crop
        rotation=Int(cg.rotationAngle)
        let portrait=abs(rotation)%180==0
        let ratio=portrait ? crop.width/crop.height:crop.height/crop.width
        guard ratio>0,ratio.isFinite else {return nil}
        let width=min(900,1440*ratio)
        rect=CGRect(x:0,y:0,width:width,height:width/ratio)
        let upright=cg.getDrawingTransform(.cropBox,rect:rect,rotate:0,preserveAspectRatio:true)
        mapping=upright.concatenating(CGAffineTransform(a:1,b:0,c:0,d:-1,tx:0,ty:rect.height))
    }
    func paint(in context:CGContext) {
        guard let native=page.pageRef else {return}
        context.saveGState()
        context.setFillColor(UIColor.white.cgColor)
        context.fill(rect)
        context.clip(to:rect)
        context.concatenate(mapping)
        context.drawPDFPage(native)
        context.restoreGState()
    }
    var fingerprint:String {
        let preview=render(scale:0.18)
        let shape="\(String(describing:bounds)) \(rotation)"
        var bytes=Data(shape.utf8)
        bytes.append(preview.pngData() ?? Data())
        return bytes.sha256
    }
    func blank()->StudyMark {StudyMark(fingerprint:fingerprint,bounds:bounds,rotation:rotation)}
    func paintRegions(_ selections:[StudyQuote]) {
        UIColor(red:1,green:0.78,blue:0.12,alpha:0.35).setFill()
        for item in selections {UIBezierPath(rect:expand(item.region)).fill()}
    }
    func render(scale:CGFloat=1.8,regions:[StudyQuote]=[])->UIImage {
        let format=UIGraphicsImageRendererFormat()
        format.opaque=true
        format.scale=scale
        return UIGraphicsImageRenderer(size:rect.size,format:format).image {r in paint(in:r.cgContext);paintRegions(regions)}
    }
    func unit(_ region:CGRect)->CGRect {
        region.standardized.intersection(rect).applying(CGAffineTransform(scaleX:1/rect.width,y:1/rect.height))
    }
    func expand(_ region:CGRect)->CGRect {
        region.applying(CGAffineTransform(scaleX:rect.width,y:rect.height))
    }
    func quote(_ region:CGRect)->StudyQuote? {
        let surface=expand(region).intersection(rect)
        guard !surface.isNull,surface.width>1,surface.height>1 else {return nil}
        let hit=page.selection(for:surface.applying(mapping.inverted()))
        let text=hit?.string?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        return StudyQuote(region:unit(surface),text:String(text.prefix(6000)))
    }
    func matches(_ search:String)->[StudyQuote] {
        guard let pdf=page.document,!search.isEmpty else {return []}
        return pdf.findString(search,withOptions:.caseInsensitive).filter{$0.pages.contains(page)}.prefix(200).compactMap {selection in
            let area=selection.bounds(for:page).applying(mapping).intersection(rect)
            guard !area.isNull,!area.isEmpty else {return nil}
            return StudyQuote(region:unit(area),text:selection.string ?? search)
        }
    }
}
