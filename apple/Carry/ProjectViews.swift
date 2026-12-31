import SwiftUI
import UniformTypeIdentifiers

private let dateFormat: DateFormatter = {
    let value=DateFormatter()
    value.locale=Locale(identifier:"en_US_POSIX")
    value.calendar=Calendar(identifier:.gregorian)
    value.dateFormat="yyyy-MM-dd"
    return value
}()
struct DueField:View {
    @Binding var value:String?
    var body:some View {
        Toggle("Due date",isOn:Binding(get:{value != nil},set:{value = $0 ? dateFormat.string(from:Date()) : nil}))
        if value != nil {
            DatePicker("Due",selection:Binding(get:{dateFormat.date(from:value ?? "") ?? Date()},
                set:{value=dateFormat.string(from:$0)}),displayedComponents:.date)
        }
    }
}

struct ProjectList:View {
    @Bindable var desk:Desk
    let account:Account
    var body:some View {
        let today=dateFormat.string(from:Date())
        let due=account.spaces.flatMap { space in
            space.details.tasks.filter { task in
                !task.done && (task.due ?? "z")<=today && (task.note==nil || account.notes.contains(where:{$0.id==task.note && $0.space==space.id}))
            }.map { (space,$0) }
        }.sorted { ($0.1.due ?? "")<($1.1.due ?? "") }
        if !due.isEmpty {
            Section("Due today or earlier") {
                ForEach(Array(due.enumerated()),id:\.offset) { _,pair in
                    Button {
                        var task=pair.1
                        task.done=true
                        Task { await desk.organize(pair.0.id,["kind":.string("task"),"task":.object(task.fields)]) }
                    } label:{
                        Label { VStack(alignment:.leading) {
                            Text(pair.1.title)
                            Text(pair.0.display(in:account.spaces)).font(.caption).foregroundStyle(.secondary)
                        } } icon:{ Image(systemName:"circle") }
                    }.accessibilityLabel("Complete "+pair.1.title)
                }
            }
        }
        Section("Projects") {
            ForEach(account.spaces) { space in
                NavigationLink {
                    ProjectScreen(desk:desk,id:space.id)
                } label:{
                    Label {
                        VStack(alignment:.leading,spacing:4) {
                            Text(space.display(in:account.spaces))
                            if !space.details.goal.isEmpty { Text(space.details.goal).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                        }
                    } icon:{Image(systemName:space.details.pinned ? "pin.fill":"folder")}
                }.accessibilityIdentifier("project.open."+space.id)
            }
            Button("New space",systemImage:"plus") { desk.panel = .space }
        }
        NavigationLink("Archive & Trash") { Form { ClosedList(desk:desk) }.navigationTitle("Archive & Trash") }
    }
}

struct ProjectScreen:View {
    @Bindable var desk:Desk
    let id:String
    @State private var query=""
    @State private var tab=0
    @State private var folder=ProjectFolder()
    @State private var editingFolder=false
    var space:Space? { desk.account?.spaces.first { $0.id==id } }
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored { Notice(desk:desk) }
            if let space,let account=desk.account {
                let org=space.details
                Section {
                    if !org.goal.isEmpty { Text(org.goal).font(.system(.title3,design:.serif)) }
                    if let due=org.due { Label(due,systemImage:"calendar") }
                    if !org.tags.isEmpty { Text(org.tags.map{"#"+$0}.joined(separator:" ")).foregroundStyle(.secondary) }
                    Button("New note",systemImage:"square.and.pencil") { desk.panel=nil;desk.new(in:space) }
                    Button("Project memory",systemImage:"books.vertical"){desk.showMemory(space:space.id)}
                    Button("Switchbook",systemImage:"tablecells"){desk.openTools(space:space.id)}
                    Button("Paper Twin",systemImage:"printer"){desk.openPaper(space.id)}
                    Button("Ask Carry",systemImage:"bubble.left.and.text.bubble.right"){desk.showAsk(space:space.id)}
                    Button("Office hours",systemImage:"person.2.wave.2"){desk.showOffice(space:space.id)}
                    Button("Practice",systemImage:"rectangle.stack"){desk.showPractice(space:space.id)}
                    Button("Lost Here",systemImage:"bookmark.circle"){desk.showLecture(note:account.notes.first(where:{$0.space==space.id})?.id)}
                    Button("Voice answers",systemImage:"waveform"){desk.showVoice(space:space.id)}
                    NavigationLink("Files & sources") { Form {SourceList(desk:desk,space:space)}.navigationTitle("Files & sources") }
                    NavigationLink("Manage project") { ProjectSettings(desk:desk,space:space) }
                }
                Picker("Project sections",selection:$tab) {
                    Text("Notes").tag(0);Text("Tasks").tag(1);Text("Activity").tag(2)
                }.pickerStyle(.segmented)
                if tab==0 { notes(space,account) }
                else if tab==1 { tasks(space,account) }
                else {
                    Section("Activity") {
                        ForEach(account.library?.activity.filter{$0.space==id} ?? []) { event in
                            VStack(alignment:.leading,spacing:5) {
                                if let key=event.decision {
                                    Button(event.label) {desk.inbox(key,tab:"Results")}
                                } else if let entry=event.calendar {
                                    NavigationLink(event.label){MoveActivity(desk:desk,event:event,entry:entry)}
                                } else {Text(event.label).font(.headline)}
                                if let note=account.notes.first(where:{$0.id==event.note && $0.space==id}) { Text(note.title.noteTitle) }
                                Text(event.by+" · "+event.at.asDate.formatted()).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else { Text("This project is no longer active.") }
        }
        .navigationTitle(space?.title ?? "Project").navigationBarTitleDisplayMode(.inline)
        .disabled(desk.busy)
        .alert("Folder",isPresented:$editingFolder) {
            TextField("Folder name",text:$folder.title)
            Button("Save folder") {
                let fields:SectionBlock=["id":.string(folder.id),"title":.string(folder.title)]
                Task { await desk.organize(id,["kind":.string("folder"),"folder":.object(fields)]) }
            }.disabled(folder.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            Button("Cancel",role:.cancel) {}
        }
    }

    @ViewBuilder func notes(_ s:Space,_ account:Account) -> some View {
        let matches=account.projectNotes(s,query:query)
        Section {
            TextField("Search this project",text:$query)
            Button("New folder",systemImage:"folder.badge.plus") { folder=ProjectFolder();editingFolder=true }
        }
        ForEach(s.details.folders+[ProjectFolder(id:"",title:"Unfiled")]) { group in
            let groupNotes=matches.filter { (s.details.items[$0.id]?.folder ?? "")==group.id }
            if !groupNotes.isEmpty || (!group.id.isEmpty && query.isEmpty) {
                Section {
                    ForEach(groupNotes) { n in
                        Button {
                            desk.select(n.id)
                            desk.panel=nil
                        } label:{
                            Label {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(n.title.noteTitle)
                                    if let item=s.details.items[n.id],!item.tags.isEmpty {
                                        Text(item.tags.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            } icon: { Image(systemName:s.details.items[n.id]?.pinned==true ? "pin":"doc.text") }
                        }
                    }
                    if !group.id.isEmpty {
                        Menu("Folder options") {
                            Button("Rename") {folder=group;editingFolder=true}
                            Button("Remove folder and keep notes",role:.destructive) {
                                Task { await desk.organize(id,["kind":.string("unfile"),"folder":.string(group.id)]) }
                            }
                        }
                    }
                } header:{ Text(group.title) }
            }
        }
        if matches.isEmpty { Text(query.isEmpty ? "Add your first note." : "No matching notes in this project.").foregroundStyle(.secondary) }
    }

    @ViewBuilder func tasks(_ s:Space,_ account:Account) -> some View {
        Section("Tasks") {
            ForEach(s.details.tasks) { task in
                if task.note==nil || account.notes.contains(where:{$0.id==task.note && $0.space==id}) {
                    HStack {
                        Button {
                            var next=task
                            next.done.toggle()
                            Task { await desk.organize(id,["kind":.string("task"),"task":.object(next.fields)]) }
                        } label:{ Image(systemName:task.done ? "checkmark.circle.fill":"circle") }
                        .accessibilityLabel(task.done ? "Reopen "+task.title : "Complete "+task.title).buttonStyle(.borderless)
                        NavigationLink { TaskEditor(desk:desk,space:s,original:task) } label: {
                            VStack(alignment:.leading) {
                                Text(task.title).strikethrough(task.done)
                                if let due=task.due { Text(due).font(.caption) }
                            }
                        }
                    }
                    ForEach((account.library?.captures ?? []).filter { $0.space==s.id && $0.task==task.id }) { capture in
                        if let note=capture.note {
                            Button { desk.select(note);desk.panel=nil } label:{
                                Label(capture.title,systemImage:"paperclip")
                            }.accessibilityHint("For "+task.title)
                        }
                    }
                    if let ink=task.ink,let note=task.note {
                        if desk.book.linkableSheets(note:note,space:s.id).contains(where:ink.current) {
                            Button("Open linked handwriting",systemImage:"pencil.tip") {
                                desk.openHandwriting(ink,note:note,space:s.id)
                            }
                            .accessibilityHint(task.title)
                            .accessibilityIdentifier("task.ink."+task.id)
                        } else {
                            Label("Original writing changed or removed",systemImage:"exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let spot=task.source {
                        NavigationLink("Source for "+task.title){PassageScreen(desk:desk,space:s.id,source:spot)}
                    }
                }
            }
            NavigationLink("Add task") { TaskEditor(desk:desk,space:s,original:ProjectTask()) }
        }
    }
}

struct TaskEditor:View {
    @Bindable var desk:Desk
    let space:Space
    @Environment(\.dismiss) var dismiss
    @State var task:ProjectTask
    @FocusState private var writingTitle:Bool
    @State private var prior:ProjectTask
    @State private var cursor:String?
    init(desk:Desk,space:Space,original:ProjectTask) {
        self.desk=desk;self.space=space;_task=State(initialValue:original)
        _prior=State(initialValue:original)
        _cursor=State(initialValue:desk.account?.cursor)
    }
    var body:some View {
        Form {
            Notice(desk:desk)
            TextField("Task",text:$task.title,axis:.vertical).focused($writingTitle).accessibilityIdentifier("task.title")
            Toggle("Completed",isOn:$task.done)
            DueField(value:$task.due)
            Picker("Related note",selection:$task.note) {
                Text("None").tag(String?.none)
                ForEach(desk.account?.notes.filter{$0.space==space.id} ?? []) { n in Text(n.title.noteTitle).tag(Optional(n.id)) }
            }.onChange(of:task.note) {_,_ in task.ink=nil}
            if desk.account?.library?.inkTasks==true,let note=task.note {
                TaskHandwriting(desk:desk,space:space.id,note:note,ink:$task.ink)
            }
            if space.details.tasks.contains(where:{$0.id==task.id}) {
                Button("Remove task",role:.destructive) {
                    Task { if await desk.organize(space.id,["kind":.string("dropTask"),"task":.string(task.id)],cursor:cursor) != nil { dismiss() } }
                }
            }
        }.navigationTitle("Task").navigationBarTitleDisplayMode(.inline).scrollDismissesKeyboard(.immediately)
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                Button("Save task") {
                    writingTitle=false
                    Task {if await desk.organize(space.id,task.change(from:prior),cursor:cursor) != nil {dismiss()}}
                }.disabled(desk.busy || task.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || task.title.utf16.count>240)
            }
            ToolbarItemGroup(placement:.keyboard) {
                Spacer()
                Button("Done") {writingTitle=false}
            }
        }
        .disabled(desk.busy)
    }
}

private struct ProjectSettings:View {
    @Bindable var desk:Desk
    let space:Space
    @State private var title:String
    @State private var fields:Organization
    @State private var tags:String
    @Environment(\.dismiss) var dismiss
    init(desk:Desk,space:Space) {
        self.desk=desk;self.space=space
        _fields=State(initialValue:space.details)
        _title=State(initialValue:space.title)
        _tags=State(initialValue:space.details.tags.joined(separator:", "))
    }
    var body:some View {
        Form {
            Notice(desk:desk)
            Section("Project details") {
                TextField("Project name",text:$title)
                TextField("Goal",text:$fields.goal,axis:.vertical)
                Picker("Priority",selection:$fields.priority) {
                    Text("Low").tag("low");Text("Normal").tag("normal");Text("High").tag("high")
                }
                DueField(value:$fields.due)
                TextField("Tags separated by commas",text:$tags)
                Button("Save project") {
                    var next:SectionBlock=["kind":.string("details"),"title":.string(title),"goal":.string(fields.goal),
                                           "tags":.strings(tags.projectTags),"priority":.string(fields.priority)]
                    if let due=fields.due {next["due"] = .string(due)}
                    send(next)
                }.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            Section("Order") {
                let group=desk.account?.spaces.filter{$0.details.pinned==space.details.pinned} ?? []
                Button(space.details.pinned ? "Unpin project":"Pin project") { send(["kind":.string("pin"),"pinned":.bool(!space.details.pinned)]) }
                Button("Move project up") {send(["kind":.string("shift"),"direction":.string("up")])}.disabled(group.first?.id==space.id)
                Button("Move project down") {send(["kind":.string("shift"),"direction":.string("down")])}.disabled(group.last?.id==space.id)
            }
            ProjectActions(desk:desk,space:space)
        }.navigationTitle("Manage project").disabled(desk.busy)
    }
    func send(_ value:SectionBlock) {
        Task { if await desk.organize(space.id,value) != nil { dismiss() } }
    }
}
