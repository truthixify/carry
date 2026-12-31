import Foundation

// The directory is built from this window's authorized snapshot. A sheet ID alone
// cannot distinguish two notebooks, and a saved page can have a newer local edit.
struct InkSearchPages {
    enum Scope { case notebook,project }
    struct Key:Hashable {
        let owner,space,note,page,stamp:String
        let device:String?
    }
    struct Sheet:Identifiable {
        let id:Key
        let title:String
        let number:Int
        let page:InkPage
    }
    struct Match:Identifiable {
        let key:Key
        let line:InkWord
        var id:String {line.id}
    }
    private(set) var sheets=[Sheet]()
    private var positions=[Key:Int]()
    private(set) var project:String?
    var version:[Key] {sheets.map(\.id)}

    init(_ book:Notebook,from anchor:String,scope:Scope,now:Date=Date()) {
        guard book.selected==anchor,let space=book.destination(of:anchor),!book.needsRecovery,book.canEdit,
              book.local.map({$0.write.owner==book.owner}) ?? true else {return}
        let closed=book.account?.library?.closed ?? []
        let hidden=Set(closed.compactMap(\.note))
        guard !hidden.contains(anchor),!closed.contains(where:{$0.space==space && $0.note==nil}) else {return}
        if let account=book.account {
            guard (account.offlineUntil ?? 0)>now.alertMS else {return}
            if let available=account.spaces.first(where:{$0.id==space}) {
                project=available.title
            } else if book.current != nil || book.local?.write.base != 0 || book.local?.write.spaceTitle==nil {
                return
            }
        }
        guard book.local?.write.base==0 || book.current != nil else {return}

        func add(_ note:String,_ saved:Note?,_ local:Draft?) {
            guard !hidden.contains(note),saved?.space==nil || saved?.space==space else {return}
            if let local {
                guard local.write.owner==book.owner,local.write.space==space,
                      local.write.base==0 || saved != nil else {return}
            } else if saved?.textBlock()==nil {return}
            let pages=Notebook.mergedSheets(saved:saved,local:local).filter{!$0.removed}
            for (index,page) in pages.enumerated() {
                let key=Key(owner:book.owner,space:space,note:note,page:page.id,stamp:page.stamp,device:book.account?.device)
                positions[key]=sheets.count
                sheets.append(Sheet(id:key,title:local?.write.title ?? saved?.title ?? "",number:index+1,page:page))
            }
        }
        add(anchor,book.current,book.local)
        guard scope == .project,project != nil,let account=book.account else {return}
        let drafts=Dictionary(book.drafts.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        let known=Set(account.notes.map(\.id))
        for draft in book.drafts where draft.id != anchor && !known.contains(draft.id) && draft.write.space==space {
            add(draft.id,nil,draft)
        }
        for note in account.notes where note.id != anchor && note.space==space {
            add(note.id,note,drafts[note.id])
        }
    }

    func sheet(for match:Match)->Sheet? {
        guard let index=positions[match.key],match.line.source.matches(sheets[index].page) else {return nil}
        return sheets[index]
    }
}

extension Notebook {
    // Verify the original selection, owner, project and page revision again at
    // the point of use. This also supports unsaved ink without copying a note.
    mutating func visitReading(_ match:InkSearchPages.Match,from anchor:String,scope:InkSearchPages.Scope,
                               insert text:String?=nil)->Bool {
        guard let sheet=InkSearchPages(self,from:anchor,scope:scope).sheet(for:match) else {return false}
        var next=self
        next.rememberLocation()
        next.selected=sheet.id.note
        guard next.canEdit,!next.needsRecovery,next.visiblePages.contains(where:match.line.source.matches) else {return false}
        if let text {
            guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.utf16.count<=16000,
                  next.sections.count<500 else {return false}
            let block=match.line.source.paragraph(text)
            next.updateSections(next.sections+[block],command:"insert")
            guard next.sections.contains(where:{$0.key==block.key}) else {return false}
        }
        next.openDocument=nil
        next.focusPage(sheet.page)
        next.rememberPaper(match.line.source.position,note:sheet.id.note,page:sheet.id.page)
        next.setWriting(true)
        self=next
        return true
    }
}

extension Desk {
    var canReadHandwriting:Bool {
        guard !locked else {return false}
        guard let session else {return account==nil}
        return session.owner==account?.owner && !session.expired && (account?.offlineUntil ?? 0)>Date().alertMS
    }

    @discardableResult
    func openReading(_ match:InkSearchPages.Match,from anchor:String,scope:InkSearchPages.Scope,
                     insert text:String?=nil)->Bool {
        guard canReadHandwriting,stored,changeBook({ book in
            guard book.visitReading(match,from:anchor,scope:scope,insert:text) else {throw CarryIssue.ink}
        }) else {return false}
        paperVisit=HandwritingVisit(owner:book.owner,note:match.key.note,reading:match.line.source)
        return true
    }

    func showOriginalWriting(_ region:InkRegion,from note:String) {
        guard canReadHandwriting,stored,book.selected==note,
              let sheet=InkSearchPages(book,from:note,scope:.notebook).sheets.first(where:{region.matches($0.page)}) else {return}
        guard changeBook({book in
            book.openDocument=nil
            book.focusPage(sheet.page)
            book.rememberPaper(region.position,note:note,page:sheet.id.page)
            book.setWriting(true)
        }) else {return}
        paperVisit=HandwritingVisit(owner:book.owner,note:note,reading:region)
    }
}
