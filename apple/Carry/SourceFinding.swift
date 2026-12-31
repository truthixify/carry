import Foundation

/// An identifier remains meaningful when a table is sorted again. The
/// displayed offsets are for opening the exact revision, never for matching a row.
struct EvidenceCell:Equatable {
    let key,row,column:String
    let unit:String?
    init?(_ headers:[String],rows:[[String]],key:Int,row:Int,column:Int,units:Int) {
        let fields=[key,column]+(units<0 ? []:[units])
        guard rows.indices.contains(row),Set(fields).count==fields.count,
              fields.allSatisfy({i in
                  headers.indices.contains(i) && rows[row].indices.contains(i) &&
                  (1...2000).contains(headers[i].utf16.count) && headers.filter{$0==headers[i]}.count==1
              }) else {return nil}
        let label=rows[row][key]
        guard !label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,label.utf16.count<=2000,
              rows.filter({$0.indices.contains(key) && $0[key]==label}).count==1,
              !rows[row][column].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        self.key=headers[key];self.row=label;self.column=headers[column]
        unit=units<0 ? nil:headers[units]
    }
    var position:SectionBlock {
        var value:SectionBlock=["kind":.string("cell"),"key":.string(key),"row":.string(row),"column":.string(column)]
        if let unit {value["unitColumn"] = .string(unit)}
        return value
    }
}

struct SourceFinding:Equatable {
    let target:EvidenceFile
    let note:String
    let revision:Int
    init?(_ source:EvidenceFile,in book:Notebook) {
        guard let current=book.current,book.selected==current.id,current.space==source.meta.space,
              source.accepts(source.meta,account:book.account),book.canEdit,!book.needsRecovery,
              book.local?.write.space==nil || book.local?.write.space==current.space else {return nil}
        target=source;note=current.id;revision=current.revision
    }

    static func hasRoom(in book:Notebook)->Bool {
        let sections=book.sections
        return sections.count<=498 && sections.lazy.filter{$0.kind=="annotation" && $0["evidence"] != nil}.count<100
    }
    func add(_ text:String,evidence:SectionBlock,to book:inout Notebook)throws {
        let words=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard self==SourceFinding(target,in:book),evidence["file"]?.string==target.meta.file,
              evidence["revision"]?.string==target.meta.revision,let position=evidence["position"]?.object,
              position.kind==(target.meta.kind=="csv" ? "cell":"passage"),evidence["capturedAt"] != nil,
              (1...16000).contains(words.utf16.count),Self.hasRoom(in:book) else {throw CarryIssue.unconfirmed}
        let paragraph=SectionBlock.block("text",text:words)
        let label=String(localized:"Source reference")
        let annotation=SectionBlock.block("annotation",text:label).setting("style",.string("citation"))
            .setting("evidence",.object(evidence))
        let next=(book.local?.write.base ?? revision)+1
        guard let citation=paragraph.anchoring(annotation,selection:Selection(length:words.utf16.count),revision:next)
            else {throw CarryIssue.unconfirmed}
        // Update the local document in one undoable edit. A pending save
        // remains a separate immutable operation until its receipt arrives.
        var copy=book
        copy.updateSections(copy.sections+[paragraph,citation],command:"insert")
        guard copy.sections.suffix(2).elementsEqual([paragraph,citation]) else {throw CarryIssue.unconfirmed}
        if copy.documentCursor==nil {copy.documentCursor=[:]}
        copy.documentCursor?[note]=SectionCursor(block:paragraph.key,selection:Selection(start:words.utf16.count))
        copy.openDocument=note;copy.setWriting(false)
        book=copy
    }
}
