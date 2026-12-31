import Foundation
import PencilKit
import UniformTypeIdentifiers

extension UTType {
    static let carryInk=UTType(exportedAs:"app.carrynotes.editable-ink",conformingTo:.json)
}

enum SheetFileError:Error {
    case invalid,large,changed,full,storage,label
    var title:String {
        switch self {
        case .invalid:return "Choose a valid Carry ink file. No pages were added."
        case .large:return "This copy is too large. Try fewer pages or a smaller drawing."
        case .changed:return "The note changed. Open the file again to review it."
        case .full:return "This note would exceed 100 pages or 500 sections. Try another note."
        case .label:return "A text box is too small. Use Fit box to text in Edit document or leave text out of the copy."
        case .storage:return "Couldn’t save the new pages. Check device storage and try again."
        }
    }
}

// This is a portable selection, never a serialized Notebook, InkPage or
// SectionBlock. No original IDs, hidden sheets, previews, account data,
// recognition, links or attached files are part of the format.
struct EditableSheets:Codable {
    static let limit=8_000_000
    private struct Label:Codable {
        let text:String
        let x,y,width,height,size,turns:Int
        init(_ label:SectionBlock) {
            text=label.bodyText
            x=label["x"]?.integer ?? 0
            y=label["y"]?.integer ?? 0
            width=label["width"]?.integer ?? 320
            height=label["height"]?.integer ?? 72
            size=Int(label.paperSize)
            turns=label.paperTurns
        }
        func makeBlock(_ page:String)throws ->SectionBlock {
            guard (1...768).contains(width),(1...1024).contains(height),
                  (0...768-width).contains(x),(0...1024-height).contains(y),
                  (8...96).contains(size),(0...3).contains(turns),text.utf16.count<=16_000 else {throw SheetFileError.invalid}
            return ["id":.string(newID()),"kind":.string("sticker"),"page":.string(page),"text":.string(text),
                    "x":.int(x),"y":.int(y),"width":.int(width),"height":.int(height),
                    "paperSize":.int(size),"paperTurns":.int(turns)]
        }
    }
    private struct Page:Codable {
        let paper:Paper
        let drawing:Data
        let labels:[Label]
    }
    private let format:String
    private let version:Int
    private let pages:[Page]

    init(from copy:PaperExport)throws {
        let visible=copy.pages.filter{!$0.removed}
        guard (1...100).contains(visible.count) else {throw SheetFileError.invalid}
        format="carry-pencilkit"
        version=1
        var total=0
        pages=try visible.map { sheet in
            try Task.checkCancellation()
            guard sheet.format=="pencilkit-1" else {throw SheetFileError.invalid}
            total+=sheet.drawing.count
            guard total<=Self.limit else {throw SheetFileError.large}
            let labels:[Label]=try copy.overlays ? copy.sections.labels(on:sheet.id).filter{$0.kind=="sticker"}.map { box in
                guard !box.needsPaperFit else {throw SheetFileError.label}
                return Label(box)
            }:[]
            return Page(paper:copy.guides ? sheet.paper:.blank,drawing:sheet.drawing,labels:labels)
        }
    }

    func bytes()throws ->Data {
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.withoutEscapingSlashes,.sortedKeys]
        let output=try encoder.encode(self)
        guard output.count<=Self.limit else {throw SheetFileError.large}
        return output
    }

    static func read(_ url:URL)throws ->RestoredSheets {
        guard url.isFileURL else {throw SheetFileError.invalid}
        let scoped=url.startAccessingSecurityScopedResource()
        defer {if scoped {url.stopAccessingSecurityScopedResource()}}
        let props=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey])
        guard props.isRegularFile==true,props.isSymbolicLink != true else {throw SheetFileError.invalid}
        guard (props.fileSize ?? .max)<=limit else {throw SheetFileError.large}
        let file=try FileHandle(forReadingFrom:url)
        defer {try? file.close()}
        guard let data=try file.read(upToCount:limit+1) else {throw SheetFileError.invalid}
        return try open(data)
    }

    // Rebuild every preview locally from the actual PencilKit data. A
    // supplied thumbnail can never stand in for a drawing during review.
    static func open(_ data:Data)throws ->RestoredSheets {
        guard data.count<=limit else {throw SheetFileError.large}
        guard let file=try? JSONDecoder().decode(Self.self,from:data),file.format=="carry-pencilkit",
              file.version==1,(1...100).contains(file.pages.count) else {throw SheetFileError.invalid}
        var restored:[InkPage]=[],blocks:[SectionBlock]=[],total=0
        for item in file.pages {
            try Task.checkCancellation()
            guard !item.drawing.isEmpty,item.drawing.count<=4_500_000,
                  blocks.count+item.labels.count<500,
                  let drawing=try? PKDrawing(data:item.drawing) else {throw SheetFileError.invalid}
            let frame=drawing.bounds
            guard drawing.strokes.isEmpty || (!frame.isNull && !frame.isInfinite &&
                frame.intersects(CGRect(origin:.zero,size:InkPage.size))) else {throw SheetFileError.invalid}
            var page=InkPage()
            page.paper=item.paper
            page.drawing=item.drawing
            page.preview=try autoreleasepool {try page.portable()}
            total+=page.drawing.count+page.preview.count
            guard page.preview.count<=4_500_000,total<=9_000_000 else {throw SheetFileError.large}
            page.rank=Double(restored.count)
            restored.append(page)
            blocks+=try item.labels.map{try $0.makeBlock(page.id)}
        }
        return RestoredSheets(pages:restored,labels:blocks)
    }
}

struct RestoredSheets:Sendable {
    let pages:[InkPage]
    let labels:[SectionBlock]
    private let previewLabels:[SectionBlock]
    var omittedFromPreview:Bool {previewLabels.count != labels.count}
    fileprivate init(pages:[InkPage],labels:[SectionBlock]) {
        self.pages=pages;self.labels=labels
        // Older files may need a manual resize. Keep all original words
        // editable, and disclose any box omitted from this local preview.
        previewLabels=labels.filter{!$0.needsPaperFit}
    }
    func preview()throws ->Data {
        try PaperExport(pages:pages,sections:previewLabels).document()
    }

    struct Destination:Equatable {
        let owner:String
        let device,note,space,operation:String?
        let revision:Int?
        let changed:Date?
        let available:Bool
        init(_ book:Notebook) {
            owner=book.owner
            device=book.account?.device
            note=book.selected
            space=book.local?.write.space ?? book.current?.space
            revision=book.current?.revision
            operation=book.local?.write.operation
            changed=book.local?.changed
            let destination=book.local?.write.space ?? book.current?.space
            let closed=book.account?.library?.closed.contains {
                $0.note == nil ? $0.space==destination:$0.note==book.selected
            } ?? false
            let accessible=book.account==nil || book.local?.write.spaceTitle != nil ||
                book.account?.spaces.contains(where:{$0.id==destination})==true
            available=accessible && !closed && book.selected != nil && book.canEdit && !book.needsRecovery
        }
    }
    func appending(to source:Notebook,at target:Destination)throws ->Notebook {
        guard target.available,source.validDrafts,target==Destination(source),
              let note=target.note,!pages.isEmpty else {throw SheetFileError.changed}
        let existing=source.pages
        guard existing.count+pages.count<=100,source.sections.count+labels.count<=500 else {throw SheetFileError.full}
        let start=(existing.last?.rank ?? -1)+1
        guard start+Double(pages.count)-1<=1_000_000_000 else {throw SheetFileError.full}
        var book=source
        var additions:[SectionBlock]=[]
        for (offset,sheet) in pages.enumerated() {
            var page=sheet.duplicate()
            page.rank=start+Double(offset)
            book.put(page,focus:offset==0)
            additions+=labels.labels(on:sheet.id).map{$0.setting("id",.string(newID())).setting("page",.string(page.id))}
        }
        if !additions.isEmpty {book.updateSections(book.sections+additions,command:"insert")}
        book.openDocument=nil
        book.setWriting(true)
        guard book.validDrafts,book.selected==note,book.local?.pending==source.local?.pending,
              book.pages.count==existing.count+pages.count,book.sections.count==source.sections.count+labels.count,
              let write=book.local?.write else {throw SheetFileError.changed}
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.withoutEscapingSlashes]
        guard try encoder.encode(write).count<=12_000_000 else {throw SheetFileError.large}
        return book
    }
}
