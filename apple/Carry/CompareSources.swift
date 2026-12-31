import SwiftUI

struct CompareSources:View {
    @Bindable var desk:Desk
    let target:EvidenceFile
    let revision:String
    var digest:String?
    var session:String?
    @State private var reviewing:TaskPassageChange?
    @State private var updated=false
    @Environment(\.scenePhase) private var phase
    @State private var attempt=0
    @State private var loaded:SourceComparison?
    @State private var failure=false
    @State private var issue:SourceComparison.Problem?
    @State private var column=""
    @State private var changes:[SourceComparison.Change]=[]
    @State private var limit=25
    @State private var query=""
    @State private var reading=false

    private var allowed:Bool {
        phase == .active && !desk.locked && !desk.offline && desk.session?.expired==false &&
        desk.session?.owner==target.owner && target.accepts(target.meta,account:desk.account)
    }
    private var request:String {allowed ? target.meta.id+"/"+revision+"/\(attempt)":"locked"}
    var body:some View {
        Form {
            if updated && allowed {Label("Task updated. Dates and reminders stayed the same.",systemImage:"checkmark.circle")}
            if !allowed || failure {
                Text(SourceComparison.Problem.access.message)
                Button("Refresh files") {
                    Task {await desk.refresh();attempt+=1}
                }.disabled(desk.busy || phase != .active || desk.locked)
            } else if let loaded {
                Section {
                    version("Selected revision",loaded.previous.meta)
                    version("Current revision",loaded.current.meta)
                }
                if let headings=loaded.headings {
                    Section {
                        Picker("Match rows by",selection:$column) {
                            Text("Choose a column").tag("")
                            ForEach(headings,id:\.self) {value in Text(value).tag(value)}
                        }
                        .accessibilityIdentifier("Comparison key")
                        .accessibilityLabel("Match rows by")
                        .accessibilityValue(column.isEmpty ? Text("Choose a column") : Text(verbatim:column))
                    } footer:{
                        Text("Choose the same identifier in both files. Row and column order can change.")
                    }
                } else {
                    Text("Comparing searchable text at each line or page number. Insertions can shift later text.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let issue {Text(issue.message)}
                else if reading {ProgressView("Checking changes")}
                else if loaded.headings==nil || !column.isEmpty {results(loaded)}
            } else if let issue {Text(issue.message)}
            else {ProgressView("Opening both revisions")}
        }.navigationTitle("Compare revisions").navigationBarTitleDisplayMode(.inline)
            .sheet(item:$reviewing) {change in
                TaskPassageReview(desk:desk,change:change){reviewing=nil;updated=true}
            }
            .onChange(of:allowed) {_,active in if !active {reviewing=nil;updated=false}}
            .task(id:request) {await read()}
            .task(id:column) {if let loaded {await compare(loaded)}}
    }
    private func version(_ label:LocalizedStringKey,_ file:FileInfo)->some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(file.name+" · v"+file.revision).font(.headline)
            Text(file.source+" · "+file.size+" · "+file.date.formatted()).font(.caption)
            Text(file.searchable).font(.footnote)
        }
    }
    @ViewBuilder private func results(_ pair:SourceComparison)->some View {
        if changes.isEmpty {
            Text(pair.previous.meta.digest==pair.current.meta.digest ?
                LocalizedStringKey("The two files have identical bytes."):
                LocalizedStringKey("The compared values match. The original files differ."))
        } else {
            let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
            let matches=changes.indices.filter{index in
                let change=changes[index]
                return term.isEmpty || [change.label,change.previous?.text,change.current?.text]
                    .contains(where:{$0?.localizedCaseInsensitiveContains(term)==true})
            }
            Section {
                Text("Differences · \(changes.count)").font(.headline)
                if changes.count>1 {
                    TextField("Find a change",text:$query).onChange(of:query) {limit=25}
                }
                if matches.isEmpty {Text("No matching changes")}
            }
            let same=TaskPassageChange.matchingTasks(in:pair,changes:changes,session:session,target:target,account:desk.account)
            if term.isEmpty && !same.isEmpty {
                Section {
                    ForEach(same) {proposal in
                        Button {
                            updated=false;reviewing=proposal
                        } label:{
                            VStack(alignment:.leading,spacing:4) {
                                Label("Review task source",systemImage:"doc.badge.clock")
                                Text(verbatim:proposal.task.title).foregroundStyle(.primary)
                                if let due=proposal.task.due,let day=proposal.proposedDay {
                                    Text("Saved · \(due)   Brief · \(day)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }.accessibilityIdentifier("Review matching requirement "+proposal.task.title)
                            .disabled(desk.busy || !desk.stored)
                    }
                } header:{Text("Same requirement, different deadline")}
                  footer:{Text("Check the matching passage before linking your task to the new plan.")}
            }
            ForEach(matches.prefix(limit),id:\.self) {i in
                let change=changes[i]
                Section {
                    Text(change.label).font(.headline)
                    side(change.previous,revision:pair.previous.meta.revision,current:false)
                    side(change.current,revision:pair.current.meta.revision,current:true)
                    ForEach(TaskPassageChange.choices(for:change,session:session,target:target,in:desk.account)) {proposal in
                        Button {
                            updated=false;reviewing=proposal
                        } label:{
                            Label("Review task · "+proposal.task.title,systemImage:"checklist")
                        }.accessibilityIdentifier("Review affected task "+proposal.task.title)
                            .disabled(desk.busy || !desk.stored)
                    }
                    if let item=change.current,let cell=pair.cell(item,key:column),
                       let finding=SourceFinding(target,in:desk.book) {
                        NavigationLink("Cite current value") {
                            WriteFinding(desk:desk,finding:finding,suggested:cell)
                        }
                    }
                }
            }
            if limit<matches.count {Button("Show more changes"){limit+=25}}
        }
    }
    @ViewBuilder private func side(_ item:SourceComparison.Side?,revision:String,current:Bool)->some View {
        if let item {
            VStack(alignment:.leading,spacing:6) {
                Text("v"+revision+" · "+item.location).font(.caption).foregroundStyle(.secondary)
                if item.text.isEmpty {Text("Empty value").italic()}
                else {Text(item.text).textSelection(.enabled)}
                if let spot=item.spot {
                    NavigationLink {
                        PassageScreen(desk:desk,space:target.meta.space,source:spot)
                    } label:{
                        Text(current ? LocalizedStringKey("Open current passage"):LocalizedStringKey("Open selected passage"))
                    }.accessibilityIdentifier(current ? "Open current passage":"Open selected passage")
                }
            }
        } else {
            Text(current ? LocalizedStringKey("Removed in the current revision"):LocalizedStringKey("Added in the current revision"))
                .font(.callout).foregroundStyle(.secondary)
        }
    }
    @MainActor private func read() async {
        let key=request,meta=target.meta
        loaded=nil;issue=nil;failure=false;changes=[];query="";limit=25;reading=false
        guard allowed else {return}
        guard let older=await desk.readFile(meta.space,meta.file,revision),!Task.isCancelled,key==request,
              let current=await desk.readFile(meta.space,meta.file,meta.revision),!Task.isCancelled,key==request else {
            if key==request && !Task.isCancelled {failure=true}
            return
        }
        do {
            let pair=try SourceComparison(older,current,target:target,revision:revision,digest:digest,account:desk.account)
            loaded=pair
            if pair.headings == nil || !column.isEmpty {await compare(pair)}
        } catch let error as SourceComparison.Problem where error != .access {issue=error}
        catch {failure=true}
    }
    @MainActor private func compare(_ pair:SourceComparison) async {
        let key=request,picked=column
        query="";issue=nil;changes=[];limit=25;reading=false
        guard allowed,pair.headings==nil || !picked.isEmpty else {return}
        reading=true
        let result=await Task.detached(priority:.userInitiated) {
            Result {try pair.changes(key:picked)}
        }.value
        guard !Task.isCancelled,key==request,picked==column else {return}
        reading=false
        switch result {
        case .success(let values):changes=values
        case .failure(let error):issue=error as? SourceComparison.Problem ?? .missing
        }
    }
}

private struct TaskPassageReview:View {
    @Bindable var desk:Desk
    let change:TaskPassageChange
    let finished:()->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var title:String
    @State private var confirming=false
    @State private var pending:PreparationCall?
    @State private var saving=false

    init(desk:Desk,change:TaskPassageChange,finished:@escaping ()->Void) {
        self.desk=desk;self.change=change;self.finished=finished
        _title=State(initialValue:change.task.title)
    }
    private var active:Bool {
        phase == .active && !desk.locked && !desk.offline && desk.stored &&
        desk.session?.owner==change.file.owner && desk.session?.expired==false && change.current(in:desk.account)
    }
    var body:some View {
        NavigationStack {
            Form {
                if !desk.message.isEmpty {Notice(desk:desk)}
                if !active {
                    Text("Return to the comparison to check the latest task and both passages.")
                } else {
                    Section("Current task") {
                        Text(change.task.title).font(.headline)
                        if let due=change.task.due {Text("Due "+due)}
                    }
                    if let day=change.proposedDay {
                        Section {
                            passage("Same passage in both versions",change.before)
                            Text("v\(change.previous.revision) → v\(change.source.revision)")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("The new brief suggests \(day).")
                        } header:{Text(change.file.meta.name)}
                          footer:{Text("Only the source version will change. Keep the plan and link this task to review its deadline separately.")}
                        Button("Use current source"){confirming=true}
                            .disabled(desk.busy || saving || change.command(title)==nil)
                    } else {
                        Section {
                            passage("Earlier requirement",change.before)
                            passage("Revised requirement",change.after)
                        } header:{Text(change.file.meta.name)}
                          footer:{Text("Check that these passages belong together. A line or page can move between versions.")}
                        Section {
                            TextField("Task title",text:$title,axis:.vertical)
                                .lineLimit(1...5).accessibilityIdentifier("Revised task title")
                            if let wording=TaskPassageChange.title(change.after),wording != title {
                                Button("Use revised wording"){title=wording}
                            }
                            if title != change.task.title {Button("Keep original title"){title=change.task.title}}
                            if change.command(title)==nil {Text("Enter a task title of up to 240 characters.")}
                        } header:{Text("Proposed task")}
                          footer:{Text("Only this task’s title and source will change. The title also appears on its calendar entry. Dates, reminders, notes and other tasks stay as they are.")}
                        Button("Update task"){confirming=true}
                            .disabled(desk.busy || saving || change.command(title)==nil)
                    }
                }
            }
            .navigationTitle("Review task").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {Button("Cancel"){dismiss()}.disabled(saving)}
                ToolbarItem(placement:.keyboard) {
                    Button("Done"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
                }
            }
            .confirmationDialog(change.proposedDay==nil ? LocalizedStringKey("Use the revised passage for this task?"):
                LocalizedStringKey("Use the same passage from the new version?"),isPresented:$confirming,titleVisibility:.visible) {
                if active {
                    Button(change.proposedDay==nil ? LocalizedStringKey("Save task changes"):LocalizedStringKey("Update source only")){save()}
                }
            } message:{if active {Text(verbatim:title)}}
            .interactiveDismissDisabled(saving)
        }
    }
    private func passage(_ caption:LocalizedStringKey,_ text:String)->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(caption).font(.caption).foregroundStyle(.secondary)
            Text(verbatim:text).font(.system(.body,design:.serif)).textSelection(.enabled)
        }
    }
    private func save() {
        guard active,!desk.busy,!saving,let command=change.command(title) else {return}
        let call=pending?.command==command ? pending!:PreparationCall(owner:change.file.owner,command:command)
        pending=call;saving=true
        Task {
            defer {saving=false}
            let reply=await desk.projectCall(call)
            guard desk.session?.owner==change.file.owner,desk.account?.device==change.file.device,!desk.locked else {return}
            if reply?.receipt?.preparation==change.job {
                finished()
            } else if !desk.offline {
                await desk.refresh(quiet:true)
            }
        }
    }
}
