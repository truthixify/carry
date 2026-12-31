import Foundation

// The notes list and on-device search must agree on which notes are visible.
// Resolve project membership before combining a draft with an accepted version.
struct ActiveNotes {
    let projects:[Space]
    let notes:[String:Note]
    private let closedSpaces,closedNotes,projectIDs:Set<String>
    private let owner:String
    private let guest:Bool

    init(_ book:Notebook) {
        let closed=book.account?.library?.closed ?? []
        let spaces=Set(closed.filter{$0.note==nil}.map(\.space))
        let hidden=Set(closed.compactMap(\.note))
        let open=(book.account?.spaces ?? []).filter{!spaces.contains($0.id)}
        let ids=Set(open.map(\.id))
        let visible=(book.account?.notes ?? []).filter{!hidden.contains($0.id) && ids.contains($0.space)}
        projects=open
        notes=Dictionary(visible.map{($0.id,$0)},uniquingKeysWith:{_,last in last})
        owner=book.owner
        guest=book.account==nil
        closedSpaces=spaces
        closedNotes=hidden
        projectIDs=ids
    }
    func includes(_ w:Write)->Bool {
        guard w.owner==owner,!closedSpaces.contains(w.space),!closedNotes.contains(w.note) else {return false}
        if let original=notes[w.note] {return original.space==w.space}
        return w.base==0 && (guest || projectIDs.contains(w.space) || w.spaceTitle != nil)
    }
}

// This index lives only while the search panel is open. Derive it from the
// current workspace, never from files left by a previous device session.
struct DeviceSearch {
    enum Kind:String,CaseIterable,Identifiable {
        case all="All",notes="Notes",drafts="Drafts",tasks="Tasks",projects="Projects",tags="Tags"
        var id:String {rawValue}
    }
    struct Stamp:Equatable {
        struct Edit:Equatable {
            let note,operation:String
            let changed:Date
            let pending,queuedBy:String?
            let preparingPages:Int
        }
        let owner,zone:String
        let device,cursor:String?
        let until:Int64?
        let edits:[Edit]
        init(_ book:Notebook) {
            owner=book.owner
            zone=book.region.timeZone.identifier
            device=book.account?.device
            cursor=book.account?.cursor
            until=book.account?.offlineUntil
            edits=book.drafts.map{Edit(note:$0.id,operation:$0.write.operation,changed:$0.changed,
                                  pending:$0.pending?.operation,queuedBy:$0.queuedBy,
                                  preparingPages:$0.write.pages?.filter{ $0.preview.isEmpty }.count ?? 0)}
        }
        func permitted(_ now:Date)->Bool {
            device==nil ? owner=="guest":(until ?? 0)>now.alertMS
        }
    }
    struct Filter:Equatable {
        var query=""
        var kind=Kind.all
        var project:String?
        var from,until:Int64?
        var offset=0
    }
    enum Destination:Equatable {
        case note(id:String,revision:Int)
        case draft(id:String)
        case project
        case task(id:String)
    }
    struct Hit:Identifiable {
        let id:Int
        let project,space,title:String
        let kind:Kind
        let at:Int64?
        let destination:Destination
        let phrase:Phrase?
        let anchor:SectionCursor?
    }
    struct Page {
        let hits:[Hit]
        let more:Bool
    }
    private struct Field {
        let text:String
        var block:String?
    }
    private struct Entry {
        let project,space,title:String
        let kind:Kind
        let at:Int64?
        let destination:Destination
        let fields:[Field]
    }
    let stamp:Stamp
    private let entries:[Entry]
    static let size=40

    init(_ book:Notebook,now:Date=Date()) throws {
        stamp=Stamp(book)
        guard stamp.permitted(now),book.validDrafts else {throw CarryIssue.wrongAccount}
        var rows:[Entry]=[]
        let available=ActiveNotes(book)
        let projects=available.projects,active=available.notes
        let names=Dictionary(projects.map{($0.id,$0.title)},uniquingKeysWith:{_,_ in ""})
        var updated:[String:Int64]=[:]
        for note in active.values {
            updated[note.space]=max(note.updatedAt,updated[note.space] ?? 0)
        }

        // Prefer the current on-device draft over older accepted text. Do
        // not expose recovered, moved or removed notes under a new project.
        var replaced=Set<String>()
        for draft in book.drafts {
            try Task.checkCancellation()
            let w=draft.write
            guard available.includes(w) else {continue}
            var selected=book
            selected.selected=draft.id
            let fields=Self.sections(selected.visibleSections)
            replaced.insert(draft.id)
            guard !w.title.isEmpty || !fields.isEmpty || !selected.visiblePages.isEmpty else {continue}
            let name=names[w.space] ?? w.spaceTitle ?? ""
            rows.append(Entry(project:name,space:w.space,title:w.title,kind:.drafts,at:draft.changed.alertMS,
                              destination:.draft(id:draft.id),fields:fields))
        }
        for note in book.account?.notes ?? [] where active[note.id]?.space==note.space && !replaced.contains(note.id) {
            try Task.checkCancellation()
            let item=Entry(project:names[note.space] ?? "",space:note.space,title:note.title,kind:.notes,at:note.updatedAt,
                           destination:.note(id:note.id,revision:note.revision),
                           fields:Self.sections(note.blocks.onVisiblePages(note.pages ?? [])))
            rows.append(item)
        }
        // A task due on Tuesday belongs to Tuesday in the selected zone.
        let calendar=book.region.calendar
        var dueDates:[String:Int64]=[:]
        func due(_ key:String?)->Int64? {
            guard let key else {return nil}
            if let result=dueDates[key] {return result}
            let parts=key.split(separator:"-").compactMap{Int($0)}
            guard parts.count==3,(1...9999).contains(parts[0]),(1...12).contains(parts[1]),(1...31).contains(parts[2]),
                  let date=calendar.date(from:DateComponents(year:parts[0],month:parts[1],day:parts[2],hour:12)),
                  calendar.dayKey(date)==key else {return nil}
            dueDates[key]=date.alertMS
            return date.alertMS
        }
        for event in book.account?.library?.activity ?? [] {
            updated[event.space]=max(event.at,updated[event.space] ?? 0)
        }
        for project in projects {
            try Task.checkCancellation()
            let org=project.details,space=project.id,at=updated[project.id]
            func append(_ kind:Kind,_ title:String,_ target:Destination,_ stamp:Int64?,_ fields:[Field]=[]){
                rows.append(Entry(project:project.title,space:space,title:title,kind:kind,at:stamp,destination:target,fields:fields))
            }
            append(.projects,project.title,.project,at,[Field(text:org.goal)])
            for tag in org.tags {append(.tags,"#"+tag,.project,at)}
            for item in org.tasks {
                if let note=item.note,active[note]?.space != space {continue}
                append(.tasks,item.title,.task(id:item.id),due(item.due) ?? at)
            }
            for note in org.items.keys.sorted() {
                guard let current=active[note],current.space==space,let tags=org.items[note]?.tags,!tags.isEmpty else {continue}
                let target:Destination=replaced.contains(note) ? .draft(id:note):.note(id:note,revision:current.revision)
                for tag in tags {append(.tags,"#"+tag,target,current.updatedAt)}
            }
        }
        entries=rows.sorted{($0.at ?? 0)>($1.at ?? 0)}
    }

    // Remote transcripts, discussions, captures and connector metadata
    // always require the service's current access check.
    static func noteText(_ blocks:[SectionBlock])->[String] {
        sections(blocks).map(\.text)
    }
    private static func sections(_ blocks:[SectionBlock])->[Field] {
        blocks.compactMap {block in
            switch block.kind {
            case "text":
                return block.bodyText.isEmpty ? nil:Field(text:block.bodyText,block:block.key)
            case "list":
                return Field(text:block["items"]?.array.compactMap(\.string).joined(separator:" ") ?? "")
            case "table":
                return Field(text:block["rows"]?.array.flatMap{$0.array}.compactMap(\.string).joined(separator:" ") ?? "")
            case "heading","link","sticker","tag":return Field(text:block.bodyText)
            default:return nil
            }
        }
    }

    func find(_ filter:Filter,now:Date=Date())throws ->Page {
        guard stamp.permitted(now),filter.query.utf16.count<=240,filter.offset>=0 else {throw CarryIssue.unconfirmed}
        if let from=filter.from,let until=filter.until,until<=from {throw CarryIssue.unconfirmed}
        var query=filter.query.trimmingCharacters(in:.whitespacesAndNewlines)
        if query.count>2,query.first=="\"",query.last=="\"" {query=String(query.dropFirst().dropLast())}
        var hits:[Hit]=[],remaining=filter.offset
        for (index,item) in entries.enumerated() {
            if index.isMultiple(of:64){try Task.checkCancellation()}
            if let project=filter.project,item.space != project {continue}
            if filter.kind != .all && item.kind != filter.kind {continue}
            if let from=filter.from,item.at.map({$0>=from}) != true {continue}
            if let until=filter.until,item.at.map({$0<until}) != true {continue}
            var phrase:Phrase?
            var anchor:SectionCursor?
            if !query.isEmpty {
                func match(_ field:Field)->Bool {
                    let text=field.text
                    guard let range=text.range(of:query,options:[.caseInsensitive,.diacriticInsensitive]),!range.isEmpty else {return false}
                    let pair=NSRange(range,in:text)
                    if let block=field.block {
                        anchor=SectionCursor(block:block,selection:Selection(start:pair.location,length:pair.length))
                    }
                    phrase=Phrase(before:String(text[..<range.lowerBound].suffix(42)),match:String(text[range]),
                                  after:String(text[range.upperBound...].prefix(68)))
                    return true
                }
                guard match(Field(text:item.title)) || item.fields.contains(where:match) else {continue}
            }
            if remaining>0 {remaining-=1;continue}
            if hits.count==Self.size {return Page(hits:hits,more:true)}
            hits.append(Hit(id:index,project:item.project,space:item.space,title:item.title,kind:item.kind,
                            at:item.at,destination:item.destination,phrase:phrase,anchor:anchor))
        }
        return Page(hits:hits,more:false)
    }
}

extension Notebook {
    mutating func openDeviceMatch(_ hit:DeviceSearch.Hit,stamp:DeviceSearch.Stamp,now:Date=Date())throws {
        guard stamp.permitted(now),stamp==DeviceSearch.Stamp(self) else {throw CarryIssue.unconfirmed}
        switch hit.destination {
        case .note(let id,let revision):
            guard note(id)?.space==hit.space,draft(id)==nil else {throw CarryIssue.unconfirmed}
            let cursor=hit.anchor
            try openSection(note:id,revision:revision,block:cursor?.block,start:cursor?.selection.start,
                            end:cursor.map{$0.selection.start+$0.selection.length})
        case .draft(let id):
            guard let draft=draft(id),draft.write.owner==owner,draft.write.space==hit.space else {throw CarryIssue.unconfirmed}
            var next=self
            next.selected=id
            next.openDocument=nil
            if let cursor=hit.anchor {
                guard let block=next.visibleSections.first(where:{$0.key==cursor.block && $0.kind=="text"}),
                      let phrase=hit.phrase else {throw CarryIssue.unconfirmed}
                let range=NSRange(location:cursor.selection.start,length:cursor.selection.length)
                guard let span=Range(range,in:block.bodyText),block.bodyText[span]==phrase.match else {throw CarryIssue.unconfirmed}
                if next.documentCursor==nil {next.documentCursor=[:]}
                next.documentCursor?[id]=cursor
                if draft.write.block==cursor.block {next.selections[id]=cursor.selection}
                next.setWriting(false)
                next.openDocument=id
            }
            self=next
        default:throw CarryIssue.unconfirmed
        }
    }
}
