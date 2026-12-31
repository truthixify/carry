import Foundation

// Only an explicit choice links the quote across devices. Its text block
// carries an opaque key. The location stays with the authorized attachment,
// so omitting a file from a copy also omits its page and region.
struct PDFCitation:Identifiable {
    let id=newID()
    let owner,device:String
    let source:StudyCitation
    let paragraph:SectionBlock
    let file:FileInfo
    let existing:SectionBlock?
    var attaching:Bool {existing==nil}

    init?(_ request:StudyDrag,in book:Notebook) {
        guard let account=book.account,let link=request.target(in:book),
              book.canCitePDF(link.source),let file=book.pdfFile(link.source),
              file.revision==link.source.revision,file.digest==link.source.digest,
              link.validLocation else {return nil}
        let prior=book.visibleSections.first {section in
            guard let ref=section.sourceReference else {return false}
            return ref.file==file.file && ref.revision==file.revision && ref.digest==file.digest
                && section["mime"] == .string("application/pdf")
        }
        guard book.sections.count+(prior==nil ? 2:1)<=500 else {return nil}
        if let points=prior?["pdfCitations"] {
            guard case .object=points else {return nil}
        }
        owner=book.owner
        device=account.device
        source=link
        paragraph=request.section
        self.file=file
        existing=prior
    }

    func applying(to book:Notebook)->Notebook? {
        guard book.owner==owner,book.account?.device==device,book.selected==source.note,book.canEdit,
              book.canCitePDF(source.source),book.pdfFile(source.source)==file,
              book.sections.count+(attaching ? 2:1)<=500 else {return nil}
        var sections=book.sections
        let target:Int
        if let existing {
            guard let index=sections.firstIndex(of:existing) else {return nil}
            target=index
        } else {
            // A concurrent attachment calls for a fresh preview, not a duplicate.
            guard !sections.contains(where:{$0.sourceReference?.id==file.id}) else {return nil}
            target=sections.count
            sections.append(["id":.string(newID()),"kind":.string("attachment"),"format":.string("carry-file-1"),
                             "name":.string(file.name),"file":.string(file.file),"revision":.string(file.revision),
                             "bytes":.int(file.bytes),"mime":.string(file.mime),"digest":.string(file.digest)])
        }
        let live=Set(sections.compactMap{$0["pdfCitation"]?.string})
        var pins=(sections[target]["pdfCitations"]?.object ?? [:]).filter{live.contains($0.key)}
        pins[id] = .object(source.location)
        sections[target]["pdfCitations"] = .object(pins)
        sections.append(paragraph.setting("pdfCitation",.string(id)))
        var next=book
        next.updateSections(sections,command:"insert")
        guard next.sections.last?.key==paragraph.key,next.pdfCitation(for:paragraph.key) != nil else {return nil}
        return next
    }
}

extension StudyCitation {
    fileprivate var validLocation:Bool {
        source.local==nil && page>=0 && page<1_000_000 && fingerprint.utf8.count==64 &&
            fingerprint.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)} &&
            area.width>0 && area.height>0 && CGRect(x:0,y:0,width:1,height:1).contains(area)
    }
    fileprivate var location:SectionBlock {
        let scale:CGFloat=1_000_000
        return ["digest":.string(source.digest),"revision":.string(source.revision),
                "page":.int(page),"fingerprint":.string(fingerprint),
                "left":.int(Int(floor(area.minX*scale))),"right":.int(Int(ceil(area.maxX*scale))),
                "top":.int(Int(floor(area.minY*scale))),"bottom":.int(Int(ceil(area.maxY*scale)))]
    }
    fileprivate init?(in note:String,source:StudySource,fields:SectionBlock) {
        func point(_ name:String)->Int? {
            guard let v=fields[name],v == .int(v.integer),(0...1_000_000).contains(v.integer) else {return nil}
            return v.integer
        }
        guard fields["digest"] == .string(source.digest),fields["revision"] == .string(source.revision),
              let page=point("page"),let fingerprint=fields["fingerprint"]?.string,
              let left=point("left"),let right=point("right"),let top=point("top"),let bottom=point("bottom"),
              right>left,bottom>top else {return nil}
        let scale:CGFloat=1_000_000
        let area=CGRect(x:CGFloat(left)/scale,y:CGFloat(top)/scale,
                        width:CGFloat(right-left)/scale,height:CGFloat(bottom-top)/scale)
        self.init(note:note,source:source,page:page,fingerprint:fingerprint,area:area)
        guard validLocation else {return nil}
    }
}

extension Notebook {
    func pdfFile(_ source:StudySource)->FileInfo? {
        account?.library?.files?.first {
            $0.file==source.file && $0.space==source.space && $0.provider=="local" && $0.kind=="pdf" &&
                $0.mime=="application/pdf"
        }
    }
    func canCitePDF(_ source:StudySource)->Bool {
        guard let account,(account.offlineUntil ?? 0)>Date().alertMS,let selected,
              source.local==nil,source.permitted(in:self),!needsRecovery,
              local.map({$0.write.owner==account.owner && ($0.write.base==0 || current != nil)}) ?? (current != nil),
              account.library?.closed.contains(where:{$0.note==selected || ($0.note==nil && $0.space==source.space)}) != true
        else {return false}
        return true
    }

    func pdfCitation(for paragraph:String)->StudyCitation? {
        guard let note=selected,let space=studyScope,
              let quote=visibleSections.first(where:{$0.key==paragraph && $0.kind=="text"}) else {return nil}
        guard let pointer=quote["pdfCitation"] else {
            guard let saved=study?.citations[paragraph],saved.note==note,saved.source.permitted(in:self) else {return nil}
            return saved
        }
        guard let key=pointer.string,UUID(uuidString:key) != nil else {return nil}
        let matches=visibleSections.filter{$0.sourceReference != nil && $0["pdfCitations"]?.object[key] != nil}
        guard matches.count==1,let attachment=matches.first,let ref=attachment.sourceReference,
              attachment["mime"] == .string("application/pdf"),
              let fields=attachment["pdfCitations"]?.object[key]?.object else {return nil}
        let source=StudySource(ref,space:space)
        guard canCitePDF(source),let head=pdfFile(source),
              head.revision != source.revision || head.digest==source.digest else {return nil}
        return StudyCitation(in:note,source:source,fields:fields)
    }
}

extension StudySource {
    fileprivate init(_ ref:SourceReference,space:String) {
        self.space=space
        file=ref.file
        revision=ref.revision
        digest=ref.digest
        name=ref.name
        local=nil
    }
}

extension Desk {
    func addPDFCitation(_ offer:PDFCitation)->Bool {
        guard !busy,!locked,stored,session?.owner==offer.owner,session?.expired==false,
              let next=offer.applying(to:book) else {return false}
        return changeBook({$0=next})
    }
}
