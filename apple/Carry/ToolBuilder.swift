import SwiftUI

struct ToolBuilder:View {
    @Bindable var desk:Desk
    @State private var draft:ToolDraft
    @State private var preview:ToolPreview?
    @State private var issue=""
    @State private var phrase=""
    @State private var posted:String?
    @State private var problem:ToolIssue?
    @State private var delete=false
    @Environment(\.dismiss) private var dismiss
    let editing:SavedTool?
    init(desk:Desk,draft:ToolDraft,editing:SavedTool?=nil) {
        self.desk=desk;self.editing=editing
        _draft=State(initialValue:draft)
    }
    private var active:Bool {
        !desk.locked && desk.book.toolAccess(draft.space,sources:draft.sources)
    }
    private var original:Bool {editing==nil}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if !active {Text("Reconnect to verify your access to the source.")}
            else if let posted {
                if let tool=desk.book.tool(posted) {
                    Section {
                        Text("Preview saved. No records are active until you approve.")
                        NavigationLink("Open saved preview"){ToolPage(desk:desk,id:tool.id)}
                    }
                } else {
                    Text("Preview kept on this device. Check pending changes in Switchbook.")
                    Button("Check for updates"){Task {await desk.refresh()}}
                }
            } else {
                summary
                if draft.current(desk.book) {
                    mapping
                    if !issue.isEmpty {Text(issue).foregroundStyle(.secondary)}
                    Section {
                        NavigationLink("Fields, controls and formulas"){
                            Form {ToolControlFields(book:$draft.book,preview:true,problem:problem)}
                                .navigationTitle("Design controls").navigationBarTitleDisplayMode(.inline)
                        }
                    }
                    ToolPrompt(desk:desk,phrase:$phrase,example:"Rename Item to Topic"){refine()}
                    finish
                } else {outdated}
            }
        }
        .onChange(of:draft){_,_ in
            if problem != nil {issue="";problem=nil}
        }
        .navigationTitle("Build a tool").navigationBarTitleDisplayMode(.inline)
        .sheet(item:$preview){p in
            ToolApproval(desk:desk,preview:p){id in
                posted=id
                if original {removeLocal()}
            }
        }
    }
    private var summary:some View {
        Section {
            Text(draft.book.title).font(.system(.title2,design:.serif).weight(.semibold))
            Text(ToolFamily.reason(draft.book.kind))
            ForEach(draft.sources){link in
                if let n=desk.book.note(link.note) {Text(n.title.noteTitle+" · revision \(link.revision)").font(.footnote)}
            }
            let linked=desk.book.tools.filter{t in t.sources.contains{source in draft.sources.contains{$0.note==source.note}}}
            if !linked.isEmpty {
                Text("Also linked to "+linked.map(\.book.title).joined(separator:", ")).font(.footnote).foregroundStyle(.secondary)
            }
        } footer:{Text("Choose which records belong. The original note stays readable, including excluded lines.")}
    }
    private var mapping:some View {
        Section {
            ForEach($draft.candidates){$candidate in
                DisclosureGroup {
                    if let source=candidate.row.source {Text("“"+source.phrase+"”").font(.callout).textSelection(.enabled)}
                    if let hint=candidate.hint {Label(hint,systemImage:"questionmark.circle").font(.footnote)}
                    Toggle("Include this record",isOn:$candidate.include)
                    ToolRowFields(book:allRows,row:$candidate.row,problem:problem)
                } label:{
                    VStack(alignment:.leading,spacing:3){
                        Label(candidate.row.label,systemImage:candidate.include ? "checkmark.circle.fill":"circle")
                        if let problem,problem.row==candidate.id {
                            Label(problem.hint(draft.chosen),systemImage:"exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                        }
                        if let hint=candidate.hint,!candidate.include {Text(hint).font(.footnote).foregroundStyle(.secondary)}
                        else if let source=candidate.row.source {Text(source.phrase).font(.caption).lineLimit(2).foregroundStyle(.secondary)}
                    }
                }
            }
            Button("Add record",systemImage:"plus"){
                draft.candidates.append(ToolCandidate(row:draft.book.newRow(),include:true))
            }.disabled(draft.candidates.count>=160)
        } header:{Text("Record mapping")} footer:{
            Text("\(draft.chosen.rows.count) included · \(draft.excluded) left out. Edit dates, amounts, links and names before continuing.")
        }
    }
    private var allRows:ToolBook {
        var b=draft.book
        b.rows=draft.candidates.map(\.row)
        return b
    }
    private var outdated:some View {
        Section {
            Text("The source changed. Compare the earlier lines with the new note before saving.")
            ForEach(draft.candidates){c in
                if let source=c.row.source {Text("Earlier · "+source.phrase)}
            }
            ForEach(draft.sources){s in
                if let n=desk.book.note(s.note) {
                    Text("Now · "+n.title.noteTitle+" · v\(n.revision)").font(.headline)
                    ForEach(n.blocks,id:\.key){p in Text(p.searchable)}
                    if desk.book.draft(n.id)==nil && draft.sources.count==1 {
                        Button("Start a separate preview from the latest note"){
                            do {
                                if original && !desk.keepToolDraft(draft) {return}
                                draft=try ToolDraft.from(n,kind:draft.book.kind,zone:draft.book.zone)
                            } catch {issue=error.localizedDescription}
                        }.disabled(!original)
                    }
                }
            }
            if !issue.isEmpty {Text(issue)}
            Button("Back to tools"){dismiss()}
        }
    }
    private var finish:some View {
        Section {
            Button("Review \(draft.chosen.rows.count) records",systemImage:"list.bullet.rectangle"){
                do {
                    preview=try desk.book.planTool(original ? "preview":"edit",reason:original ? "Save this proposal for review.":"Update this proposal.",
                            current:editing,book:draft.chosen,space:draft.space,sources:draft.sources)
                    issue=""
                } catch {show(error)}
            }.disabled(draft.unchanged)
            if original {
                Button("Keep a draft on this device"){if desk.keepToolDraft(draft) {dismiss()}}
                if desk.book.toolDrafts?.contains(where:{$0.id==draft.id})==true {
                    Button("Delete this draft",role:.destructive){delete=true}
                        .confirmationDialog("Delete this local draft?",isPresented:$delete){
                            Button("Delete draft",role:.destructive){removeLocal();dismiss()}
                        }
                }
            }
            Button("Cancel",role:.cancel){dismiss()}
        } footer:{Text("A draft stays here. Saving a preview sends the selection to this private project for review.")}
    }
    private func removeLocal(){
        guard desk.book.toolDrafts?.contains(where:{$0.id==draft.id})==true else {return}
        _=desk.changeBook{$0.toolDrafts?.removeAll{$0.id==draft.id}}
    }
    private func show(_ error:Error){
        problem=error as? ToolIssue
        issue=problem?.hint(draft.chosen) ?? error.localizedDescription
    }
    private func refine(){
        do {
            let revision=try ToolRefinement(phrase,in:draft.book)
            var next=revision.edited
            if let rule=revision.rule {
                guard next.policies.count==1 else {throw ToolIssue(message:"Change the dated rule after activation.")}
                next.policies[0].formulas=rule.formulas
                issue="This sets the initial calculation for every row. After activation you can apply a new rule from a specific date."
            } else {issue=revision.explanation}
            draft.book=next;phrase=""
        } catch {show(error)}
    }
}

struct ToolChoose:View {
    @Bindable var desk:Desk
    let noteID:String
    @State private var kind="list"
    @State private var phrase=""
    @State private var problem=""
    @State private var draft:ToolDraft?
    private var note:Note? {
        guard !desk.locked,let n=desk.book.note(noteID),desk.book.toolAccess(n.space,sources:[ToolAnchor(n)]) else {return nil}
        return n
    }
    var body:some View {
        Form {
            if let note {
                Section {
                    Text(note.title.noteTitle).font(.system(.title2,design:.serif))
                    Text("Saved revision \(note.revision)")
                    if desk.book.draft(note.id) != nil {Text("Save your note changes first.")}
                    let existing=desk.book.tools.filter{$0.sources.contains(where:{$0.note==note.id})}
                    ForEach(existing){item in
                        NavigationLink(item.book.title+" · "+item.label){ToolPage(desk:desk,id:item.id)}.accessibilityIdentifier("tool.existing")
                    }
                }
                ToolPrompt(desk:desk,phrase:$phrase,example:"Track attendance from these notes",label:"Suggest controls"){
                    if let match=ToolFamily.suggest(phrase){kind=match;problem=""}
                    else {problem="Choose the kind of list you want to keep."}
                }
                Section {
                    Picker("Build",selection:$kind){
                        ForEach(ToolFamily.all,id:\.self){k in Text(ToolFamily.label(k)).tag(k)}
                    }
                    Text(ToolFamily.reason(kind))
                    if !problem.isEmpty {Text(problem)}
                    Button("Choose records"){
                        do {draft=try ToolDraft.from(note,kind:kind,zone:AgendaSelection(desk.book).zone.identifier,block:desk.toolNote==note.id ? desk.toolBlock:nil)}
                        catch {problem=error.localizedDescription}
                    }.disabled(desk.book.draft(note.id) != nil)
                } footer:{Text("Use saved text, lists, tables or a transcript you placed in this note. Check every suggestion before saving.")}
                Button("Dismiss suggestion",role:.cancel){desk.toolNote=nil;desk.toolRequest=nil;desk.panel=nil}
            } else {Text("Check your access to this note.")}
        }.navigationTitle("From a note").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard let note,phrase.isEmpty else {return}
            phrase=desk.toolRequest ?? ""
            let p=note.blocks.first{desk.toolNote != note.id || desk.toolBlock==nil || $0.key==desk.toolBlock}
            let text=note.title+" "+String(p?.searchable.prefix(1200) ?? "")
            kind=ToolFamily.suggest(phrase) ?? ToolFamily.suggest(text) ?? "list"
        }
        .navigationDestination(isPresented:Binding(get:{draft != nil},set:{if !$0 {draft=nil}})){
            if let draft {ToolBuilder(desk:desk,draft:draft)}
        }
    }
}
