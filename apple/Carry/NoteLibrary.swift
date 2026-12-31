import Foundation

extension Space {
    var isDefaultNotes:Bool {
        title.trimmingCharacters(in:.whitespacesAndNewlines).localizedCaseInsensitiveCompare("My Notes") == .orderedSame
    }
}

// Browsing is window-local. Selecting a collection must never change the
// selected note, create a draft or send the user's search to a service.
struct NotesBrowser:Equatable {
    enum Order {case modified,title}
    enum Layout {case list,gallery}
    enum Filter {case everything,pinned,drafts,handwriting}
    var project:String?
    var query=""
    var order=Order.modified
    var layout=Layout.list
    var filter=Filter.everything

    mutating func browse(_ id:String?=nil) {
        project=id
        filter = .everything
        query=""
    }
}

struct NoteLibrary {
    struct Row:Identifiable {
        enum State {case saved,local,waiting,paused,changed}
        let id,space,title:String
        let project:String?
        let edited:Date
        let pinned:Bool
        let state:State
        let page:InkPage?
        let pageCount:Int
        let paperOnly:Bool
        let labels:[SectionBlock]
        let preview:String
        private let search:[String]

        init(note:Note?,draft:Draft?,project:Space?,projects:[Space],device:String?)throws {
            let entry=draft?.write
            guard let id=entry?.note ?? note?.id,let space=entry?.space ?? note?.space,
                  let edited=draft?.changed ?? note?.updatedAt.asDate else {throw CarryIssue.unconfirmed}
            self.id=id
            self.space=space
            self.edited=edited
            title=(entry?.title ?? note?.title ?? "").noteTitle
            self.project=project?.display(in:projects) ?? (device==nil ? nil:entry?.spaceTitle)
            let filing=project?.details.items[id]
            pinned=filing?.pinned==true
            if let draft {
                if draft.paused(on:device) {state = .paused}
                else if draft.pending != nil {state = .waiting}
                else if draft.write.base>0 && draft.write.base != note?.revision {state = .changed}
                else {state = .local}
            } else {state = .saved}

            let pages=Notebook.mergedSheets(saved:note,local:draft).filter{!$0.removed}
            page=pages.first
            pageCount=pages.count
            // Match the editor's local text override without materializing a
            // separate copy of the entire notebook for every result.
            let visible=Notebook.noteSections(saved:note,local:draft).onVisiblePages(pages)
            labels=pages.first.map{visible.labels(on:$0.id)} ?? []
            paperOnly = !pages.isEmpty && visible.allSatisfy {block in
                if block.kind=="text" {return block.bodyText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
                return block["page"] != nil && (block.kind=="sticker" || block.kind=="attachment")
            }
            let words=DeviceSearch.noteText(visible)
            let first=words.lazy.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
                .first{!$0.isEmpty} ?? pages.first?.label ?? ""
            preview=first.prefix(300).split(whereSeparator:\.isWhitespace).joined(separator:" ")
            let folder=project?.details.folders.first{$0.id==filing?.folder}?.title
            search=[title,self.project ?? "",folder ?? ""]+(filing?.tags ?? [])+words+pages.map(\.label)
        }

        func matches(_ browser:NotesBrowser,terms:[String])->Bool {
            if let project=browser.project,space != project {return false}
            switch browser.filter {
            case .everything:break
            case .drafts:if state == .saved {return false}
            case .pinned:if !pinned {return false}
            case .handwriting:if page==nil {return false}
            }
            return terms.allSatisfy{term in search.contains{$0.localizedStandardContains(term)}}
        }
    }

    let stamp:DeviceSearch.Stamp
    let rows:[Row]
    let projects:[Space]
    let recovery:[String]

    init(_ book:Notebook,now:Date=Date())throws {
        let current=DeviceSearch.Stamp(book)
        guard current.permitted(now),book.validDrafts else {throw CarryIssue.wrongAccount}
        stamp=current
        let available=ActiveNotes(book)
        projects=available.projects
        let byID=Dictionary(projects.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        var values:[Row]=[],excluded=Set<String>(),detached:[String]=[]
        let device=book.account?.device
        for draft in book.drafts {
            try Task.checkCancellation()
            excluded.insert(draft.id)
            guard available.includes(draft.write) else {
                // Keep the recovery action, never index unavailable words or
                // combine a local version with a different project's content.
                if draft.write.base>0 && draft.write.owner==book.owner {detached.append(draft.id)}
                continue
            }
            values.append(try Row(note:available.notes[draft.id],draft:draft,project:byID[draft.write.space],
                              projects:available.projects,device:device))
        }
        for note in available.notes.values where !excluded.contains(note.id) {
            try Task.checkCancellation()
            values.append(try Row(note:note,draft:nil,project:byID[note.space],projects:available.projects,device:device))
        }
        rows=values.sorted {a,b in a.edited==b.edited ? a.id<b.id:a.edited>b.edited}
        recovery=detached
    }

    func results(_ browser:NotesBrowser)->[Row] {
        let terms=browser.query.split(whereSeparator:\.isWhitespace).map(String.init)
        let matches=rows.filter{$0.matches(browser,terms:terms)}
        if browser.order == .modified {return matches}
        return matches.sorted {$0.title.localizedStandardCompare($1.title) == .orderedAscending}
    }
}

extension Desk {
    func resetLibrary() {
        landing = .notes
        notesBrowser=NotesBrowser()
        showLibrary=true
    }

    func browseNotes(in space:Space?=nil) {
        guard !locked else {return}
        if let space,!ActiveNotes(book).projects.contains(where:{$0.id==space.id}) {return}
        pendingEditorFocus=nil
        notesBrowser.browse(space?.id)
        landing = .notes
        showLibrary=true
    }

    var libraryProject:Space? {
        guard landing == .notes,let id=notesBrowser.project else {return nil}
        return account?.spaces.first{$0.id==id}
    }

    func openLibraryNote(_ id:String,from library:NoteLibrary) {
        guard stored,!locked,session?.expired != true,session?.owner==account?.owner,
              library.stamp.permitted(Date()),library.stamp==DeviceSearch.Stamp(book) else {
            message=book.region.label("Your notes changed. Choose the note again.")
            return
        }
        let available=ActiveNotes(book)
        var openPaper=false
        if library.recovery.contains(id) {
            guard let local=book.draft(id),local.write.owner==book.owner,
                  !available.includes(local.write),local.write.base>0 else {return}
        } else {
            guard let row=library.rows.first(where:{$0.id==id}),
                  notesBrowser.project==nil || row.space==notesBrowser.project else {return}
            if let draft=book.draft(id) {
                guard draft.write.space==row.space,available.includes(draft.write) else {return}
            } else if available.notes[id]?.space != row.space {return}
            openPaper=row.paperOnly || notesBrowser.filter == .handwriting
        }
        select(id,openPaper:openPaper,resumeDocument:true)
    }
}
