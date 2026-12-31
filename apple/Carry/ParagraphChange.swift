import Foundation

// A comparison can be applied only to the same surviving paragraph. Neither
// the earlier document nor the saved one replaces the rest of a local draft.
struct ParagraphChange:Identifiable,Equatable {
    let owner,device,space,note,id:String
    let previousRevision,savedRevision,number:Int
    let earlier,saved,working:SectionBlock

    static func between(_ prior:Note,and book:Notebook,now:Date=Date())->[Self] {
        guard let account=book.account,(account.offlineUntil ?? 0)>now.alertMS,
              let latest=book.current,prior.id==latest.id,prior.space==latest.space,
              prior.revision>0,prior.revision<latest.revision,
              account.spaces.contains(where:{$0.id==latest.space}),
              account.library?.closed.contains(where:{$0.note==latest.id || ($0.note==nil && $0.space==latest.space)}) != true,
              book.destination(of:latest.id)==latest.space,!book.needsRecovery,book.canEdit,
              book.local.map({$0.write.owner==account.owner}) ?? true else {return []}
        let old=Dictionary(grouping:prior.blocks.onVisiblePages(prior.pages ?? []),by:\.key)
        let accepted=Dictionary(grouping:latest.blocks.onVisiblePages(latest.pages ?? []),by:\.key)
        let current=book.visibleSections
        let counts=Dictionary(grouping:current,by:\.key)
        return current.enumerated().compactMap {offset,local in
            guard local.kind=="text",!local.key.isEmpty,counts[local.key]?.count==1,
                  let earlier=old[local.key]?.first,earlier.kind=="text",old[local.key]?.count==1,
                  let saved=accepted[local.key]?.first,saved.kind=="text",accepted[local.key]?.count==1,
                  earlier.bodyText != saved.bodyText || local.bodyText != saved.bodyText else {return nil}
            return Self(owner:account.owner,device:account.device,space:latest.space,note:latest.id,id:local.key,
                        previousRevision:prior.revision,savedRevision:latest.revision,number:offset+1,
                        earlier:earlier,saved:saved,working:local)
        }
    }

    // Apply the regular editor's mark and question rules. Keep local order,
    // unsupported sections, ink, pending delivery and other cursors untouched.
    func replacing(in book:Notebook,with text:String,from prior:Note)->Notebook? {
        guard text.utf16.count<=100_000,text != working.bodyText,
              Self.between(prior,and:book).contains(self) else {return nil}
        var sections=book.sections
        guard let index=sections.firstIndex(where:{$0.key==id}),sections[index]==working else {return nil}
        sections[index]=working.replacing(text)
        var next=book
        next.updateSections(sections,command:"edit")
        guard next.sections.first(where:{$0.key==id})==sections[index],next.validDrafts else {return nil}
        // A cursor in the replaced paragraph must not bisect a surrogate pair.
        func adjusted(_ cursor:Selection)->Selection {
            let range=cursor.range(in:working.bodyText)
            if range.length==0 {
                let old=working.bodyText as NSString,new=text as NSString
                if range.location<=new.length,text.containsOffsets(range),
                   old.substring(to:range.location)==new.substring(to:range.location) {
                    return Selection(start:range.location,length:0)
                }
                let tail=old.length-range.location
                if tail<=new.length,text.containsOffsets(NSRange(location:new.length-tail,length:0)),
                   old.substring(from:range.location)==new.substring(from:new.length-tail) {
                    return Selection(start:new.length-tail,length:0)
                }
            }
            let mark:SectionBlock=["start":.int(range.location),"end":.int(NSMaxRange(range))]
            if let moved=shiftedRange(working.bodyText,text,mark),text.containsOffsets(moved) {
                return Selection(start:moved.location,length:moved.length)
            }
            return Selection(start:text.utf16.count,length:0)
        }
        if let cursor=next.documentCursor?[note],cursor.block==id {
            next.documentCursor?[note]=SectionCursor(block:id,selection:adjusted(cursor.selection))
        }
        if let pos=next.drafts.firstIndex(where:{$0.id==note}),
           let cursor=next.drafts[pos].sectionSelection?[id] {
            next.drafts[pos].sectionSelection?[id]=adjusted(cursor)
        }
        if next.local?.write.block==id,let cursor=next.selections[note] {
            next.selections[note]=adjusted(cursor)
        }
        return next
    }
}

extension Desk {
    func revisionForParagraph(_ change:ParagraphChange)->Note? {
        guard !locked,panel == .history,let session,!session.expired,session.owner==change.owner,
              let prior=history.first(where:{$0.id==change.note && $0.revision==change.previousRevision}),
              ParagraphChange.between(prior,and:book).contains(change) else {return nil}
        return prior
    }

    func applyParagraph(_ change:ParagraphChange,text:String)->Bool {
        guard !busy,stored,let prior=revisionForParagraph(change),
              let next=change.replacing(in:book,with:text,from:prior),
              changeBook({$0=next}) else {return false}
        history=[]
        panel=nil
        return true
    }
}
