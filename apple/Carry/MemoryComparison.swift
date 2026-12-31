import Foundation

// A comparison belongs to a single lookup. Only the two result identifiers
// are retained. Excerpts always come from the currently authorized response.
struct MemoryComparison:Equatable {
    private(set) var first:String?
    private(set) var second:String?
    private(set) var chosen:String?
    var active:Bool {first != nil}
    var comparing:Bool {second != nil && chosen==nil}

    mutating func select(_ id:String,from results:[MemoryResult]) {
        guard results.count>1,results.contains(where:{$0.id==id}) else {return}
        if first==nil {first=id}
        else if second==nil {
            if first==id {self=MemoryComparison()} else {second=id}
        } else if id==first || id==second {chosen=id}
    }
    func visible(_ results:[MemoryResult])->[MemoryResult] {
        guard let first else {return results}
        guard let a=results.first(where:{$0.id==first}) else {return []}
        guard let second else {return results}
        guard let b=results.first(where:{$0.id==second}) else {return []}
        if let chosen {return [a,b].filter{$0.id==chosen}}
        return [a,b]
    }
}

extension MemoryResult {
    func citation(for anchor:ProjectMemoryAnchor,in book:Notebook)->AnswerCitation? {
        guard case .answer(let id,let digest)=anchor.origin,let words=anchor.words(in:book),
              let draft=book.voice(id),draft.citation==nil,draft.canEdit,
              hit.space==anchor.space,book.memory?.answerCitation==true,resolves(in:book),
              let source=hit.source,let first=link["start"]?.integer,let end=link["end"]?.integer,
              AnswerCitation.file(source,space:anchor.space,in:book) != nil else {return nil}
        let proposed=draft.item.source+" "+words
        guard words.utf16.count<=6000,proposed.utf16.count<=100000,
              draft.turn.rewrite.isEmpty || draft.turn.rewrite.utf8.elementsEqual(proposed.utf8) else {return nil}
        // The receipt covers the full displayed passage. Search can
        // highlight a smaller range within it.
        let passage=SourceSpot(file:source.file,revision:source.revision,part:source.part,start:first,end:end)
        return AnswerCitation(source:passage,proof:proof,fact:fact,answerDigest:digest)
    }

    private func linkedFile(_ id:String,revision:String,account:Account)->Bool {
        guard let meta=account.library?.files?.first(where:{
            $0.file==id && $0.space==hit.space && $0.revision==revision
        }) else {return false}
        if meta.provider=="local" {return true}
        return account.library?.box?.contains{
            $0.space==hit.space && $0.file==id && ["active","moved","renamed"].contains($0.status ?? "")
        }==true
    }

    func resolves(in book:Notebook)->Bool {
        let h=hit
        guard let account=book.account,!proof.isEmpty,link.kind==h.kind,!h.archived,
              account.spaces.contains(where:{$0.id==h.space}),link["space"] == .string(h.space),
              let start=link["start"]?.integer,let end=link["end"]?.integer,
              start>=0,end>start,end-start<=1200,end-start==h.excerpt.match.utf16.count,
              link["start"] == .int(start),link["end"] == .int(end) else {return false}
        if let source=h.source {
            // Search highlights the query. The saved link can include
            // more of the surrounding passage on that same line.
            return h.kind=="file" && source.part>=0 && h.note==nil && h.thread==nil &&
                source.file==h.file && source.revision==h.fileRevision &&
                source.start>=start && source.end<=end && source.end>source.start &&
                link["file"] == .string(source.file) && link["revision"] == .string(source.revision) &&
                link["part"] == .int(source.part) && linkedFile(source.file,revision:source.revision,account:account)
        }
        guard let note=h.note,let saved=book.note(note),saved.revision==h.revision,saved.space==h.space,
              link["note"] == .string(note),link["revision"] == .int(saved.revision),
              let block=h.block,let paragraph=saved.textBlock(block) else {return false}
        for claim in account.library?.claims ?? [] where claim.space==h.space && claim.note==note && claim.block==block {
            guard ["valid","kept"].contains(claim.state),let file=claim.source["file"]?.string,
                  let revision=claim.current,linkedFile(file,revision:revision,account:account) else {return false}
        }
        guard let left=h.start,let right=h.end,left>=0,right>=left,right<=paragraph.text.utf16.count else {return false}
        if let thread=h.thread {
            // Comment offsets refer to the discussion message, whereas the
            // hit range points to its anchor in the note.
            guard let message=h.message,let version=h.threadVersion,version>0 else {return false}
            return h.kind=="comment" && link["thread"] == .string(thread) &&
                link["message"] == .string(message) && link["version"] == .int(version)
        }
        guard h.kind=="note",link["block"] == .string(block),left>=start,right<=end,right>left,
              end<=paragraph.text.utf16.count else {return false}
        return (paragraph.text as NSString).substring(with:NSRange(location:start,length:end-start))==h.excerpt.match
    }
}

extension MemoryPage {
    func answers(_ call:MemoryCall,in book:Notebook)->Bool {
        guard owner==call.owner,operation==call.command["operation"]?.string,valid(in:book) else {return false}
        guard let results else {return true}
        switch call.command.kind {
        case "exact","related":
            let spaces=Set(call.command["spaces"]?.array.compactMap(\.string) ?? [])
            return !spaces.isEmpty && results.allSatisfy{spaces.contains($0.hit.space)}
        case "inspect":
            guard let id=call.command["fact"]?.string else {return false}
            return results.count<=1 && results.allSatisfy{$0.fact==id}
        default:return false
        }
    }

    func usable(in book:Notebook,at now:Date=Date())->Bool {
        guard catalog.stamp==book.memory?.stamp,valid(in:book,at:now) else {return false}
        return results==nil || now.timeIntervalSince(checked.asDate)<=60
    }
}
