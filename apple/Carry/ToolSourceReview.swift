import Foundation

// Changing a phrase never silently replaces the ledger row. The owner can
// relink it and opt in to individual edits without losing other corrections.
struct ToolSourceReview {
    struct Line:Identifiable {
        enum Choice:Hashable {case leave,add,update(String)}
        let source:ToolSource
        let hint:String?
        var candidate:ToolRow
        var choice:Choice = .leave
        var fields=Set<String>()
        var includeDay=false
        var id:String {candidate.id}
        var target:String? {if case .update(let key)=choice {return key};return nil}

        mutating func choose(_ value:Choice) {
            guard choice != value else {return}
            choice=value;fields=[];includeDay=false
        }
    }
    let tool:SavedTool
    let anchors:[ToolAnchor]
    let owner:String
    let skipped:Int
    var lines:[Line]

    init(_ tool:SavedTool,in b:Notebook,now:Date=Date())throws {
        guard tool==b.tool(tool.id) else {throw CarryIssue.unconfirmed}
        var anchors=[ToolAnchor](),proposals=[Line](),skipped=0
        var existing=tool.book.rows
        var linkMap=[String:String]()
        for ref in tool.sources {
            guard let note=b.note(ref.note),note.space==tool.space,b.draft(ref.note)==nil else {
                throw ToolIssue(message:"Save changes to the linked note first.")
            }
            anchors.append(ToolAnchor(note))
            if ref.revision==note.revision {continue}
            let draft=try ToolDraft.from(note,kind:tool.book.kind,zone:tool.book.zone,now:now)
            skipped+=draft.skipped
            for candidate in draft.candidates {
                let row=candidate.row
                guard let source=row.source else {continue}
                // Count occurrences. A second identical line still needs a decision.
                if let i=existing.firstIndex(where:{
                    $0.source?.note==ref.note && $0.source?.block==source.block &&
                    $0.source?.phrase==source.phrase && $0.cells["event"]==row.cells["event"]
                }) {
                    linkMap[row.id]=existing.remove(at:i).id
                } else {
                    proposals.append(Line(source:source,hint:candidate.hint,candidate:row))
                }
            }
        }
        for i in proposals.indices {
            for field in tool.book.fields where field.type=="link" {
                if let key=proposals[i].candidate.cells[field.id],let accepted=linkMap[key] {
                    proposals[i].candidate.cells[field.id]=accepted
                }
            }
        }
        self.tool=tool;self.owner=b.owner;self.anchors=anchors;self.lines=proposals;self.skipped=skipped
    }
    func current(_ b:Notebook)->Bool {
        owner==b.owner && b.tool(tool.id)==tool && !anchors.isEmpty &&
        anchors.allSatisfy{b.note($0.note)?.revision==$0.revision && b.draft($0.note)==nil}
    }

    func preview(in b:Notebook)throws->ToolPreview {
        guard current(b) else {throw CarryIssue.unconfirmed}
        var book=tool.book
        let fields=Set(book.fields.filter{!$0.computed}.map(\.id))
        var selected=Set<String>(),links=[String:String]()
        for line in lines {
            if let target=line.target {
                guard selected.insert(target).inserted else {
                    throw ToolIssue(message:String(localized:"Choose each existing record only once."))
                }
                links[line.id]=target
            }
        }
        for line in lines where line.choice != .leave {
            guard let note=b.note(line.source.note),note.space==tool.space,line.candidate.source==line.source,
                  anchors.contains(ToolAnchor(note)),line.source.revision==note.revision,
                  let block=note.blocks.first(where:{$0.key==line.source.block}),
                  ApplicationLine.lines(block).contains(where:{$0.raw.trimmingCharacters(in:.whitespacesAndNewlines)==line.source.phrase})
            else {throw CarryIssue.unconfirmed}
            var row=line.candidate
            if let target=line.target {
                guard var previous=tool.book.row(target),previous.source?.note==line.source.note,
                      line.fields.isSubset(of:fields) else {throw CarryIssue.unconfirmed}
                if line.includeDay {previous.day=row.day}
                for field in line.fields {previous.cells[field]=row.cells[field]}
                previous.source=line.source
                row=previous
            }
            for field in book.fields where field.type=="link" {
                guard let key=row.cells[field.id],!key.isEmpty else {continue}
                if let mapped=links[key] {row.cells[field.id]=mapped}
                else if tool.book.row(key)==nil && !lines.contains(where:{$0.choice == .add && $0.id==key}) {
                    throw ToolIssue(message:String(localized:"Choose the linked record before reviewing this mapping."))
                }
            }
            book=try book.updating(row,adding:line.choice == .add)
        }
        return try b.planTool("remap",reason:"Review existing records against the latest note.",current:tool,book:book,sources:anchors)
    }
}
