import SwiftUI

struct ToolPage:View {
    @Bindable var desk:Desk
    let id:String
    @State private var preview:ToolPreview?
    @State private var issue=""
    private var item:SavedTool? {!desk.locked ? desk.book.tool(id):nil}
    private var pending:ToolPost? {desk.book.toolQueue.first{$0.call.tool==id}}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if let pending {ToolPending(desk:desk,item:pending)}
            if let t=item {
                heading(t)
                if !issue.isEmpty {Text(issue)}
                if pending==nil {controls(t)}
                if t.state != "detached" {
                    Section("Accepted totals"){
                        ToolTotals(report:t.report)
                        if t.report.totals.isEmpty && t.report.advice.isEmpty {Text("\(t.book.rows.count) records")}
                    }
                    ToolRows(desk:desk,tool:t,editable:pending==nil && t.current(desk.book) && t.state=="active")
                    Section("Calculations"){ToolFormulaInfo(book:t.book)}
                }
                Section {
                    NavigationLink("History · \(t.history.count) changes"){ToolHistory(desk:desk,tool:t)}
                    if pending==nil && t.state != "preview" && t.state != "detached" {
                        Button("Return to plain note"){plan("detach",t,"Hide the controls and keep the records and history.")}
                    }
                }
                ToolExport(file:ToolFile(data:t))
            } else if pending==nil {
                Text("This tool is unavailable. Check your current project, note and access.")
            }
        }
        .navigationTitle(item?.book.title ?? "Switchbook").navigationBarTitleDisplayMode(.inline)
        .sheet(item:$preview){p in ToolApproval(desk:desk,preview:p)}
    }
    private func heading(_ t:SavedTool)->some View {
        Section {
            Text(t.book.title).font(.system(.title2,design:.serif).weight(.semibold))
            Text(t.label+" · v\(t.version) · schema \(t.schema) · rule \(t.rule)").font(.footnote)
            ForEach(t.sources){ref in
                if let n=desk.book.note(ref.note) {
                    Button(n.title.noteTitle+" · source v\(ref.revision)",systemImage:"doc.text"){
                        if desk.book.note(ref.note)?.space==t.space {desk.select(ref.note);desk.panel=nil}
                    }
                }
            }
            if t.state=="preview" {Text("Check the controls and values before activation. This preview has no active actions.")}
            if t.state=="detached" {Text("The original note is available without controls. Reopen to work with the saved records again.")}
            if !t.current(desk.book) {Label("Review the changed source before working with these records.",systemImage:"exclamationmark.circle")}
        } footer:{Text("Private to this account. Buttons affect only the records here.")}
    }
    @ViewBuilder private func controls(_ t:SavedTool)->some View {
        Section {
            if !t.current(desk.book) {
                NavigationLink("Compare the source"){ToolRemap(desk:desk,tool:t)}
            } else if t.state=="preview" {
                Button("Review activation",systemImage:"checkmark.circle"){plan("activate",t,"Activate the reviewed controls in this project.")}
                if t.book.rule==1 {
                    NavigationLink("Edit preview"){
                        ToolBuilder(desk:desk,draft:ToolDraft(space:t.space,sources:t.sources,book:t.book,
                            candidates:t.book.rows.map{ToolCandidate(row:$0,include:true)}),editing:t)
                    }
                }
                Button("Request another notice"){plan("retry",t,"Send this preview back to Notifications. Muted categories stay muted.")}
            } else if t.state=="active" {
                NavigationLink {
                    ToolEditRow(desk:desk,tool:t,row:t.book.newRow(),adding:true)
                } label:{Label("Add record",systemImage:"plus")}
                NavigationLink("Change controls or rules"){ToolSettings(desk:desk,tool:t)}
                NavigationLink(t.book.kind=="invoices" ? "Draft an invoice":"Make a readable copy"){ToolSummaryPage(desk:desk,tool:t)}
                Button("Pause tool"){plan("pause",t,"Keep the history and pause record changes.")}
            } else {
                Button("Reopen tool"){plan("resume",t,"Use the saved rules and records again.")}
            }
            if t.state=="preview" {Button("Discard proposal",role:.destructive){plan("reject",t,"Remove this proposed tool and keep the original note.")}}
        }
    }
    private func plan(_ kind:String,_ tool:SavedTool,_ reason:String){
        do {preview=try desk.book.planTool(kind,reason:reason,current:tool);issue=""}
        catch {issue=error.localizedDescription}
    }
}
extension ToolBook {
    // A filtered view can be empty on the day the owner creates a register.
    // Keep every row reachable even if a custom tool only defines filters.
    var allRowsView:Int {views.firstIndex{$0.field==nil && $0.style=="list"} ?? -1}
}
struct ToolRows:View {
    @Environment(\.locale) private var locale
    @Bindable var desk:Desk
    let tool:SavedTool
    let editable:Bool
    @State private var query=""
    @State private var selectedView:Int?
    private var selection:Int {
        guard let selectedView,book.views.indices.contains(selectedView) else {return book.allRowsView}
        return selectedView
    }
    @State private var order:String?
    @State private var descending=false
    private var book:ToolBook {tool.book}
    private var layout:ToolView {
        book.views.indices.contains(selection) ? book.views[selection]:ToolView(label:"Records",style:"list",sort:"day")
    }
    private var results:[ToolRow] {
        book.filtered(layout,report:tool.report,query:query,order:order,descending:descending)
    }
    var body:some View {
        let visible=results
        Section {
            TextField("Find a record",text:$query)
            if !book.views.isEmpty {
                Picker("View",selection:Binding(get:{selection},set:{selectedView=$0;order=nil})){
                    if book.allRowsView == -1 {Text("All records").tag(-1)}
                    ForEach(book.views.indices,id:\.self){index in Text(book.views[index].label).tag(index)}
                }
            }
            Picker("Sort by",selection:$order){
                Text("View default").tag(nil as String?)
                Text("Record date").tag(Optional("day"))
                ForEach(book.fields){field in Text(field.label).tag(Optional(field.id))}
            }
            if order != nil {Toggle("Descending",isOn:$descending)}
            if visible.isEmpty {
                if book.rows.isEmpty {Text("Add a record to get started.")}
                else {Button("Show all records"){query="";selectedView=nil;order=nil}}
            }
            else if layout.style=="table" {table(visible)}
            else {
                ForEach(visible){r in
                    NavigationLink {ToolRecord(desk:desk,tool:tool,row:r,editable:editable)} label:{
                        ToolRowSummary(region:desk.book.region,book:book,row:r,result:tool.report.row(r.id),dated:layout.style=="schedule")
                    }.accessibilityIdentifier("tool.row")
                }
            }
        } header:{Text("Records · \(visible.count) of \(book.rows.count)")}
    }
    private func table(_ rows:[ToolRow])->some View {
        ScrollView(.horizontal){
            Grid(alignment:.leading,horizontalSpacing:24,verticalSpacing:12){
                GridRow {
                    Text("Date")
                    ForEach(book.fields){field in Text(field.label)}
                }.font(.headline)
                ForEach(rows){row in
                    GridRow {
                        NavigationLink(desk.book.region.dayLabel(row.day)){ToolRecord(desk:desk,tool:tool,row:row,editable:editable)}
                            .buttonStyle(.borderless)
                        ForEach(book.fields){f in
                            Text(book.display(tool.report.row(row.id)?.cells[f.id] ?? "",field:f,row:row,locale:locale))
                                .frame(maxWidth:280,alignment:.leading)
                        }
                    }
                }
            }
        }
    }
}
private struct ToolRowSummary:View {
    let region:AccountPreferences
    @Environment(\.locale) private var locale
    let book:ToolBook
    let row:ToolRow
    let result:ToolReport.Line?
    let dated:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:5){
            if dated {Text(region.dayLabel(row.cells["due"] ?? row.day)).font(.caption).foregroundStyle(.secondary)}
            Text(row.label).font(.headline)
            if let result {
                let fields=book.fields.filter{$0.id != "name" && !(result.cells[$0.id] ?? "").isEmpty}
                Text(fields.prefix(5).map{book.display(result.cells[$0.id] ?? "",field:$0,row:row,locale:locale)}.joined(separator:" · "))
                    .font(.callout).lineLimit(3)
                ForEach(result.notes.indices,id:\.self){i in Text(result.notes[i]).font(.footnote).foregroundStyle(.secondary)}
            }
        }
    }
}

struct ToolRecord:View {
    @Bindable var desk:Desk
    let tool:SavedTool
    let row:ToolRow
    let editable:Bool
    @State private var preview:ToolPreview?
    @State private var issue=""
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        Form {
            if !desk.locked,let live=desk.book.tool(tool.id),live.version==tool.version {
                Section("Record"){ToolReadRow(book:tool.book,row:row,report:tool.report)}
                if let source=row.source,let note=desk.book.note(source.note),note.space==tool.space {
                    Button("Open source in "+note.title.noteTitle){
                        if note.revision==source.revision {desk.openSection(note:note.id,revision:source.revision,block:source.block)}
                        else {desk.select(note.id);desk.panel=nil}
                    }
                }
                if editable && live.current(desk.book) && !desk.book.toolQueue.contains(where:{$0.call.tool==tool.id}){
                    Section("Controls"){
                        if let move=tool.report.moves?.first(where:{$0.id==row.id}) {
                            Button("Review suggested time"){reschedule(move)}
                        }
                        ForEach(tool.book.actions.indices,id:\.self){i in
                            Button(tool.book.actions[i].label){act(i)}
                        }
                        NavigationLink("Correct this entry"){
                            ToolEditRow(desk:desk,tool:tool,row:row,adding:false)
                        }
                        Button("Remove this record",role:.destructive){act(nil)}
                    }
                }
                if !issue.isEmpty {Text(issue)}
            } else {Text("The record changed. Return to the tool to check the latest version.")}
        }
        .navigationTitle(row.label).navigationBarTitleDisplayMode(.inline)
        .sheet(item:$preview){p in ToolApproval(desk:desk,preview:p){_ in dismiss()}}
    }
    private func reschedule(_ move:ToolReport.Move){
        do {
            let updated=try tool.book.updating(move.moving(row),adding:false)
            preview=try desk.book.planTool("correct",reason:"Move only this entry into the available time.",current:tool,book:updated)
            issue=""
        } catch {issue=error.localizedDescription}
    }
    private func act(_ index:Int?){
        do {
            var updated=tool.book
            let reason:String,kind:String
            if let i=index {
                updated=try updated.control(i,row:row.id,on:updated.day())
                reason=tool.book.actions[i].label;kind=updated.rows.count>tool.book.rows.count ? "add":"correct"
            } else {
                updated.rows.removeAll{$0.id==row.id}
                kind="remove";reason="Remove this record from the active list and keep its history."
            }
            preview=try desk.book.planTool(kind,reason:reason,current:tool,book:updated)
            issue=""
        } catch {issue=(error as? ToolIssue)?.hint(tool.book) ?? error.localizedDescription}
    }
}
struct ToolEditRow:View {
    @Bindable var desk:Desk
    let tool:SavedTool
    @State var row:ToolRow
    let adding:Bool
    @State private var preview:ToolPreview?
    @State private var reason=""
    @State private var issue=""
    @State private var problem:ToolIssue?
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        Form {
            if !desk.locked,tool==desk.book.tool(tool.id),tool.current(desk.book) {
                Section {
                    ToolRowFields(book:tool.book,row:$row,problem:problem)
                    TextField(adding ? "Reason · optional":"Reason for the correction",text:$reason,axis:.vertical)
                }
                if !issue.isEmpty {Text(issue)}
                Button("Review record"){
                    do {
                        let changed=try tool.book.updating(row,adding:adding)
                        preview=try desk.book.planTool(adding ? "add":"correct",reason:reason.isEmpty ? "Add a record.":reason,current:tool,book:changed)
                        issue="";problem=nil
                    } catch {
                        problem=error as? ToolIssue
                        issue=problem?.hint(tool.book) ?? error.localizedDescription
                    }
                }.disabled(!adding && reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            } else {Text("The source or rule changed. Reopen the current tool before applying this entry.")}
        }
        .onChange(of:row){_,_ in problem=nil;issue=""}
        .navigationTitle(adding ? "Add record":"Correct a record")
        .sheet(item:$preview){p in ToolApproval(desk:desk,preview:p){_ in dismiss()}}
    }
}
