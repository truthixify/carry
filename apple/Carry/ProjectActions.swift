import SwiftUI
import UniformTypeIdentifiers

struct FilingPanel:View {
    @Bindable var desk:Desk
    let space:Space
    let note:Note
    @State private var fields:Filing
    @State private var tags:String
    init(desk:Desk,space:Space,note:Note) {
        self.desk=desk;self.space=space;self.note=note
        let value=space.details.items[note.id] ?? Filing()
        _fields=State(initialValue:value)
        _tags=State(initialValue:value.tags.joined(separator:", "))
    }
    var body:some View {
        Section(note.title.noteTitle) {
            Picker("Folder",selection:$fields.folder) {
                Text("Unfiled").tag(String?.none)
                ForEach(space.details.folders) { f in Text(f.title).tag(Optional(f.id)) }
            }
            TextField("Tags separated by commas",text:$tags)
            Toggle("Pin note",isOn:$fields.pinned)
            Toggle("Private · exclude from copies and moves",isOn:$fields.private)
            Button("Save organization") {
                var value:SectionBlock=["kind":.string("file"),"note":.string(note.id),"tags":.strings(tags.projectTags),
                                        "pinned":.bool(fields.pinned),"private":.bool(fields.private)]
                if let folder=fields.folder { value["folder"] = .string(folder) }
                Task { if await desk.organize(space.id,value) != nil { desk.panel=nil } }
            }.disabled(desk.busy)
        }
        ProjectActions(desk:desk,space:space,note:note)
    }
}

struct ProjectActions:View {
    @Bindable var desk:Desk
    let space:Space
    var note:Note?
    @State private var destination:String?
    var body:some View {
        let target=destination ?? space.id
        Section("Copies and moves") {
            if let note,space.details.items[note.id]?.private == true {
                Text("This private note stays in its project.").foregroundStyle(.secondary)
            } else {
                if note != nil {
                    Picker("Destination project",selection:Binding(get:{target},set:{destination=$0})) {
                        ForEach(desk.account?.spaces ?? []) { s in Text(s.display(in:desk.account?.spaces ?? [])).tag(s.id) }
                    }
                }
                NavigationLink(note == nil ? "Duplicate project":"Duplicate note") {
                    ProjectPreview(desk:desk,space:space.id,note:note?.id,purpose:"copy",destination:note==nil ? nil : target)
                }
                if let note,target != space.id {
                    NavigationLink("Move note") {
                        ProjectPreview(desk:desk,space:space.id,note:note.id,purpose:"move",destination:target)
                    }
                }
            }
            NavigationLink("PDF or editable ZIP") {
                if let account=desk.account {
                    PortablePanel(desk:desk,account:account,space:space.id,note:note?.id,outgoing:true)
                        .navigationTitle("Import & export")
                }
            }
            NavigationLink(note==nil ? "Export project":"Export note") {
                ProjectPreview(desk:desk,space:space.id,note:note?.id,purpose:"export")
            }
        }
        Section {
            if note==nil {
                NavigationLink("Archive project") { ProjectPreview(desk:desk,space:space.id,purpose:"archive") }
            }
            NavigationLink("Move to Trash") { ProjectPreview(desk:desk,space:space.id,note:note?.id,purpose:"trash") }
        }
    }
}

struct ClosedList:View {
    @Bindable var desk:Desk
    var body:some View {
        let items=desk.account?.library?.closed ?? []
        if items.isEmpty { Text("There are no archived or trashed items.") }
        ForEach(items) { item in
            Section {
                Text(item.title.noteTitle).font(.headline)
                Text((item.note==nil ? "Project":"Note")+" · "+item.id.prefix(6)).font(.caption)
                if item.state=="removing" {
                    Button("Resume removal",role:.destructive) { send(item,"finishRemoval") }
                } else {
                    if let until=item.recoverUntil {
                        Text("Recoverable through "+until.asDate.formatted(date:.abbreviated,time:.omitted)+" unless you delete it permanently.").font(.footnote)
                    }
                    Button("Restore") {send(item,"restore")}
                    NavigationLink(item.state=="trash" ? "Delete permanently":"Move to Trash") {
                        ProjectPreview(desk:desk,space:item.space,note:item.note,purpose:item.state=="trash" ? "erase":"trash")
                    }
                }
            } header:{ Text(item.state=="trash" ? "Trash":item.state=="removing" ? "Removal interrupted":"Archive") }
        }
    }
    func send(_ item:ClosedItem,_ kind:String) {
        var change:SectionBlock=["kind":.string(kind)]
        if let note=item.note { change["note"] = .string(note) }
        Task {
            if await desk.organize(item.space,change) != nil {
                desk.message = kind=="restore" ? "Restored. Jobs stayed paused." : "Permanent removal complete."
            }
        }
    }
}

private struct PortableProject:Transferable {
    let data:Data
    static var transferRepresentation:some TransferRepresentation {
        DataRepresentation(exportedContentType:.json) { item in item.data }.suggestedFileName("Carry.json")
    }
}

private struct ProjectPreview:View {
    @Bindable var desk:Desk
    let space:String
    var note:String?
    let purpose:String
    var destination:String?
    @State private var target=newID()
    @State private var plan:ProjectInventory?
    @State private var title=""
    @State private var confirmation=""
    @State private var file:PortableProject?
    @State private var waiting=true
    var caption:String {
        switch purpose {
        case "copy":return "Make a copy"
        case "archive":return "Archive project"
        case "move":return "Move note"
        case "trash":return "Move to Trash"
        case "erase":return "Delete permanently"
        default:return "Prepare export"
        }
    }
    var body:some View {
        Form {
            Notice(desk:desk)
            if let p=plan {
                Section(p.title.noteTitle+" · "+(note ?? space).prefix(6)) {
                    ForEach(p.items) { item in
                        LabeledContent(item.title.noteTitle,value:item.excluded ? "Excluded":item.trashed ? "In Trash":"Revision \(item.revision)")
                    }
                    LabeledContent("Files",value:"\(p.files)")
                    LabeledContent("Handwritten pages",value:"\(p.pages)")
                    LabeledContent("Tasks",value:"\(p.tasks)")
                    LabeledContent("Queued jobs",value:"\(p.pending)")
                    LabeledContent("Awaiting review",value:"\(p.reviews)")
                    LabeledContent("Drafts on this device",value:String(desk.book.drafts.filter{$0.write.space==space && (note==nil || $0.id==note)}.count))
                }
                Section("What changes") {
                    switch purpose {
                    case "copy":
                        TextField("Copy name",text:$title)
                        if let name=p.destinationTitle { LabeledContent("Destination",value:name) }
                        Text("Only you can open the copy. \(p.excluded) notes are excluded. \(p.external) references are outside the project or unsupported. No permissions, invitations or jobs transfer.")
                    case "move":
                        Text("Move to \(p.destinationTitle ?? "the chosen project") with its history and linked tasks. The original folder and pin are cleared. Queued jobs stop.")
                    case "archive":
                        Text("Remove from Today, search and active work. Jobs stop and stay paused after restoration.")
                    case "trash":
                        Text("Queued jobs stop. You can recover this for at least 30 days unless you confirm permanent deletion.")
                    case "erase":
                        Text("Permanently remove the saved content, revisions, jobs and related reviews. Other devices may still hold local copies. This cannot be undone.")
                        TextField("Type DELETE to confirm",text:$confirmation).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    default:
                        Text("Share a private JSON file containing saved content and original drawings. Local drafts, history, permission grants and jobs are left out.")
                    }
                    if let file {
                        ShareLink(item:file,preview:SharePreview("Carry.json")) { Label("Share export",systemImage:"square.and.arrow.up") }
                    } else {
                        Button(caption,role:purpose=="erase" || purpose=="trash" ? .destructive:nil) {
                            Task { await apply(p) }
                        }.disabled(desk.busy || (purpose=="erase" && confirmation != "DELETE") ||
                            (purpose=="copy" && title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty))
                    }
                }
            } else if waiting { ProgressView("Loading saved contents…") }
            else { Button("Review again") { Task { await load() } } }
        }.navigationTitle("Review").task { await load() }
    }
    func load() async {
        waiting=true
        defer {waiting=false}
        let dest=purpose=="copy" && note==nil ? target:destination
        let request=Call(action:"inventory",owner:desk.account?.owner,note:note,space:space,purpose:purpose,destination:dest)
        if let value=await desk.projectCall(request)?.inventory {
            plan=value
            title=String((value.title.noteTitle+" copy").prefix(100))
        }
    }
    func apply(_ p:ProjectInventory) async {
        if purpose=="export" {
            let request=Call(action:"exportProject",owner:desk.account?.owner,cursor:p.cursor,note:note,space:space,proof:p.proof)
            if let value=await desk.projectCall(request)?.project,let data=try? JSONEncoder().encode(value) {
                file=PortableProject(data:data)
            }
            return
        }
        var change:SectionBlock=["kind":.string(purpose),"proof":.string(p.proof)]
        if let note { change["note"] = .string(note) }
        if let dest=p.destination { change["destination"] = .string(dest) }
        if purpose=="copy" {change["title"] = .string(title)}
        if purpose=="erase" {change["confirm"] = .string(confirmation)}
        guard let result=await desk.organize(space,change,cursor:p.cursor) else { return }
        if purpose=="erase" {
            var finish:SectionBlock=["kind":.string("finishRemoval")]
            if let note {finish["note"] = .string(note)}
            if await desk.organize(space,finish) != nil { desk.message="Permanent removal complete." }
        } else if let id=result.receipt?.note { desk.select(id) }
        desk.panel=nil
    }
}
