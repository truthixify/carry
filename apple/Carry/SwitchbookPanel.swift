import SwiftUI
import UniformTypeIdentifiers

struct SwitchbookPanel:View {
    @Bindable var desk:Desk
    @State private var importing=false
    @State private var transfer:ToolFile?
    @State private var problem=""
    @State private var text=""
    private var space:Space? {desk.account?.spaces.first{$0.id==desk.toolSpace}}
    var body:some View {
        Group {
            if desk.locked || desk.account==nil {
                ContentUnavailableView("Switchbook is locked",systemImage:"lock")
            } else if let id=desk.toolSelection {
                ToolPage(desk:desk,id:id).toolbar {back}
            } else if let note=desk.toolNote {
                ToolChoose(desk:desk,noteID:note).toolbar {back}
            } else {index}
        }
    }
    private var back:some ToolbarContent {
        ToolbarItem(placement:.topBarTrailing){
            Button("All tools"){desk.toolSelection=nil;desk.toolNote=nil;desk.toolRequest=nil}
        }
    }
    private var index:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if let account=desk.account {
                if account.spaces.isEmpty {Text("Start a project and save a note to build your first tool.")}
                else {
                    Picker("Project",selection:$desk.toolSpace){
                        if space==nil {Text("Choose a project").tag(nil as String?)}
                        ForEach(account.spaces){s in Text(s.display(in:account.spaces)).tag(Optional(s.id))}
                    }
                }
                if let space {
                    if (account.offlineUntil ?? 0)>Date().alertMS {contents(space,account)}
                    else {Text("Reconnect to check your access to this project.")}
                }
                Button("Check for changes",systemImage:"arrow.clockwise"){Task {await desk.refresh()}}.disabled(desk.busy)
            }
        }.fileImporter(isPresented:$importing,allowedContentTypes:[.json]){result in
            guard !desk.locked,case let .success(url)=result else {return}
            let access=url.startAccessingSecurityScopedResource()
            defer {if access {url.stopAccessingSecurityScopedResource()}}
            do {
                let props=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
                guard props.isRegularFile==true,(props.fileSize ?? .max)<=8_000_000 else {throw PickedSource.Problem.size}
                transfer=try ToolFile.open(Data(contentsOf:url))
                problem=""
            } catch {problem=(error as? ToolIssue)?.message ?? "Choose an editable Switchbook JSON file up to 8 MB. Your original stays unchanged."}
        }
        .onChange(of:desk.toolSpace){_,_ in transfer=nil;text="";problem=""}
    }
    @ViewBuilder private func contents(_ space:Space,_ account:Account)->some View {
        let active=desk.book.tools.filter{$0.space==space.id && desk.book.tool($0.id) != nil}
        let local=(desk.book.toolDrafts ?? []).filter{$0.space==space.id && desk.book.toolAccess(space.id,sources:$0.sources)}
        let pending=desk.book.toolQueue.filter{$0.call.space==space.id && desk.book.toolAccess(space.id,sources:$0.call.sources)}
        if !pending.isEmpty {
            Section("On this device") {
                ForEach(pending){item in
                    NavigationLink {
                        ToolPage(desk:desk,id:item.call.tool)
                    } label:{
                        VStack(alignment:.leading){
                            Text(item.call.book.title)
                            Text(item.problem ?? "Waiting for sync").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if !active.isEmpty {
            Section("Tools and previews") {
                ForEach(active){tool in
                    NavigationLink {ToolPage(desk:desk,id:tool.id)} label:{
                        VStack(alignment:.leading,spacing:5) {
                            Label(tool.book.title,systemImage:"tablecells")
                            Text(tool.label+" · \(tool.book.rows.count) records · v\(tool.version)").font(.footnote)
                            if !tool.current(desk.book) {Text("Review the source change").foregroundStyle(.secondary)}
                        }
                    }
                }
            }
        }
        if !local.isEmpty {
            Section("Local drafts"){
                ForEach(local){copy in
                    NavigationLink(copy.book.title){ToolBuilder(desk:desk,draft:copy)}
                }
            }
        }
        ForEach(Array((account.library?.tools ?? []).enumerated()),id:\.offset){_,entry in
            if case let .newer(raw)=entry,raw.object["space"]?.string==space.id {
                UnsupportedTool(value:raw)
            }
        }
        let notes=account.notes.filter{$0.space==space.id}
        Section {
            if notes.isEmpty {Text("Save a note here to start a tool.")}
            else {
                TextField("Find a source note",text:$text)
                ForEach(notes.filter{text.isEmpty || $0.title.localizedCaseInsensitiveContains(text)}){n in
                    NavigationLink {
                        ToolChoose(desk:desk,noteID:n.id)
                    } label:{Label(n.title.noteTitle,systemImage:"doc.text")}
                }
            }
        } header:{Text("Build from a note")} footer:{
            Text("Turn saved lines into editable records, buttons and calculations. A preview leaves your note intact.")
        }
        Section {
            Button("Open an exported tool",systemImage:"square.and.arrow.down"){importing=true}
            if let transfer {
                NavigationLink("Review "+(transfer.book?.title ?? "file")){
                    ToolImport(desk:desk,space:space.id,file:transfer)
                }
            }
            if !problem.isEmpty {Text(problem)}
        }
    }
}
private struct UnsupportedTool:View {
    let value:Value
    @State private var exporting=false
    var body:some View {
        Section {
            Text("This tool needs a compatible version of Carry. Its data is preserved.")
            if let bytes=try? JSONEncoder().encode(value) {
                Button("Save untouched record"){exporting=true}
                    .fileExporter(isPresented:$exporting,document:SavedOriginal(data:bytes),contentType:.json,
                                  defaultFilename:"Original tool"){_ in}
            }
        }
    }
}
private struct ToolImport:View {
    @Bindable var desk:Desk
    let space:String
    let file:ToolFile
    @State private var selected:String?
    @State private var problem=""
    @State private var preview:ToolPreview?
    @State private var posted:String?
    var body:some View {
        Form {
            if let posted {
                NavigationLink("View imported preview"){ToolPage(desk:desk,id:posted)}
            } else if !desk.locked,(desk.account?.offlineUntil ?? 0)>Date().alertMS,let book=file.book {
                Section {
                    Text(book.title).font(.headline)
                    Text("\(book.rows.count) records · \(book.rule) rules · \(file.data?.history.count ?? 0) history entries")
                    if let report=file.data?.report ?? file.pending?.expected {ToolTotals(report:report)}
                    if let data=file.data {NavigationLink("Read file history"){ToolHistory(desk:desk,tool:data,readOnly:true)}}
                } footer:{Text("The original history stays in the file. A new private preview brings in editable records and rules without importing source access or previous approvals.")}
                Section("Attach a new copy"){
                    Picker("Source note",selection:$selected){
                        Text("Choose a saved note").tag(nil as String?)
                        ForEach(desk.account?.notes.filter{$0.space==space && desk.book.draft($0.id)==nil} ?? []){note in
                            Text(note.title.noteTitle).tag(Optional(note.id))
                        }
                    }
                    Button("Review imported copy"){
                        guard let note=desk.book.note(selected),note.space==space else {return}
                        do {
                            let copy=try file.workingCopy()
                            preview=try desk.book.planTool("import",reason:"Start a new preview from an exported tool.",book:copy,space:space,sources:[ToolAnchor(note)])
                        } catch {problem=error.localizedDescription}
                    }.disabled(selected==nil)
                    if !problem.isEmpty {Text(problem)}
                }
            }
        }
        .navigationTitle("Imported tool")
        .sheet(item:$preview){p in ToolApproval(desk:desk,preview:p){posted=$0}}
    }
}

struct ToolPending:View {
    @Bindable var desk:Desk
    let item:ToolPost
    @State private var preview:ToolPreview?
    @State private var problem=""
    @State private var discard=false
    var body:some View {
        let c=item.call
        if !desk.locked,c.owner==desk.book.owner,desk.book.toolAccess(c.space,sources:c.sources) {
            Section {
                Text(c.book.title).font(.headline)
                Text(item.problem ?? "Waiting for the service to confirm this change.")
                Text("Device copy · based on v\(c.version), rule \(c.rule)").font(.footnote)
                ToolTotals(report:c.expected)
                DisclosureGroup("Waiting records"){
                    ForEach(c.book.rows){r in ToolReadRow(book:c.book,row:r,report:c.expected)}
                }
                Button("Check Sync"){Task {await desk.refresh()}}.disabled(desk.busy)
                if item.problem != nil,let current=desk.book.tool(c.tool),current.current(desk.book),c.kind=="add" {
                    Button("Review this entry under the current rule"){
                        do {preview=try ToolRestore.rebase(item,onto:current,notebook:desk.book)}
                        catch {problem=error.localizedDescription}
                    }
                }
                if !problem.isEmpty {Text(problem)}
                if item.problem != nil || (desk.book.ledger.entries[item.id]?.attempts ?? 0)==0 {
                    Button("Discard waiting change",role:.destructive){discard=true}.disabled(desk.busy)
                        .confirmationDialog("Discard only this waiting change?",isPresented:$discard,titleVisibility:.visible) {
                            Button("Discard change",role:.destructive){
                                guard !desk.busy,desk.book.toolQueue.contains(item) else {return}
                                _=desk.changeBook{$0.toolQueue.removeAll{$0.id==item.id}}
                            }
                        } message:{Text("Export it first to keep your copy. Accepted records are unchanged.")}
                }
            } header:{Text("Saved on this device")}
            ToolExport(file:ToolFile(pending:c))
                .sheet(item:$preview){p in ToolApproval(desk:desk,preview:p,replacing:item)}
        }
    }
}
