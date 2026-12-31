import SwiftUI

struct PlacesPanel:View {
    @Bindable var desk:Desk
    var body:some View {
        Section {
            if let when=desk.book.refreshed {Text("Last synced "+when.formatted()).font(.caption)}
            if desk.places.isEmpty {Text("No saved places. Save a place from a synced note.")}
            ForEach(desk.places) { c in
                NavigationLink {
                    ReturnScreen(desk:desk,place:c)
                } label:{
                    VStack(alignment:.leading,spacing:4) {
                        Text(c.title?.noteTitle ?? "Saved place").font(.headline)
                        Text(c.project+" · "+String(c.space.prefix(6))+" · "+c.device).font(.caption)
                        Text(c.position?.next ?? c.reason)
                        Text(c.at.asDate.formatted()).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } footer:{Text("Choose a place to review it. Your current note and cursor stay where they are until you follow.")}
    }
}

struct ReturnScreen:View {
    @Bindable var desk:Desk
    let place:SavedPlace
    @State private var value:ReturnPoint?
    @State private var checked=""
    @State private var retry=0
    @State private var clear=false
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    private var key:String {(desk.account?.cursor ?? "")+"-"+String(retry)+(phase == .active ? "a":"i")}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if !desk.places.contains(where:{$0.id==place.id}) {Text("This place changed. Return to saved places to see the latest.")}
            else if checked==key,let value,phase == .active {
                let c=value.checkpoint
                Section {
                    Text(c.project+" · "+c.device+" · "+c.at.asDate.formatted()).font(.caption)
                    Text(c.title?.noteTitle ?? "Saved place").font(.headline)
                    if let quoted=value.excerpt {CheckedPhrase(value:quoted)}
                    if let task=c.task {Label(task,systemImage:"checklist")}
                    if let question=c.question {Label(question,systemImage:"questionmark.bubble")}
                }
                if let passage=value.passage {
                    Section("Source") {PassageCard(desk:desk,space:c.space,passage:passage)}
                }
                if let p=c.position {
                    Section("Activity") {
                        Text(p.activity)
                        Text(p.next).font(.headline)
                        Button("Follow on this device"){
                            desk.openSection(note:p.note,revision:p.revision,block:p.block,start:p.start,end:p.end,passage:p.source)
                        }
                    }
                }
                Section {
                    Text(c.reason)
                    if desk.account?.spaces.contains(where:{$0.id==c.space})==true {
                        NavigationLink("Open project") {ProjectScreen(desk:desk,id:c.space)}
                    } else {NavigationLink("Archive & Trash"){Form {ClosedList(desk:desk)}}}
                    ForEach(desk.book.drafts.filter{$0.write.space==c.space}) { draft in
                        Button("Review draft · "+draft.write.title.noteTitle) {
                            desk.select(draft.id);desk.panel=nil
                        }
                    }
                    Button("Clear saved place",role:.destructive){clear=true}.disabled(desk.busy)
                        .confirmationDialog("Clear on every device?",isPresented:$clear) {
                            Button("Clear on all devices",role:.destructive){
                                Task {
                                    let call=PlaceCall(action:"checkpoint",owner:desk.account?.owner,operation:newID(),space:c.space,previous:c.id)
                                    if await desk.projectCall(call) != nil {dismiss()}
                                }
                            }
                        }
                }
            } else if checked != key {ProgressView("Checking saved place…")}
            else {Text("Reconnect to check this place.")}
            Button("Refresh place"){retry+=1}
        }.navigationTitle("Saved place")
            .task(id:key){
                value=nil
                guard phase == .active else {return}
                let stamp=key
                let call=PlaceCall(action:"resume",owner:desk.account?.owner,space:place.space,checkpoint:place.id)
                let result=await desk.readBound(call)
                guard !Task.isCancelled else {return}
                checked=stamp;value=result?.resume
            }
    }
}

struct SavePlaceForm:View {
    @Bindable var desk:Desk
    let note:Note
    @State private var previous:String?
    @State private var revision=0
    @State private var block=""
    @State private var task=""
    @State private var question=""
    @State private var ref=""
    @State private var activity=""
    @State private var next=""
    @State private var selection=Selection()
    @State private var feedback:[Discussion]=[]
    @State private var sourceView:FoundPassage?
    @State private var checked=""
    @Environment(\.scenePhase) private var phase
    var project:Space? {desk.account?.spaces.first{$0.id==note.space}}
    var latest:SavedPlace? {desk.places.first{$0.space==note.space}}
    var paragraphs:[SectionBlock] {note.blocks.filter{$0.kind=="text"}}
    var tasks:[ProjectTask] {project?.details.tasks.filter{!$0.done && ($0.note==nil || $0.note==note.id)} ?? []}
    var annotations:[SectionBlock] {
        note.blocks.filter{$0.kind=="annotation" && $0["style"] == .string("question") && $0["resolved"] != .bool(true) && $0["detached"] != .bool(true)}
    }
    var related:SourceSpot? {tasks.first{$0.id==task}?.source}
    var chosen:SourceSpot? {desk.chosenPassage?.space==note.space ? desk.chosenPassage?.source:nil}
    var source:SourceSpot? {ref=="chosen" ? chosen:ref=="task" ? related:nil}
    var key:String {(desk.account?.cursor ?? "")+"-"+task+ref+(phase == .active ? "a":"i")}
    var valid:Bool {
        !block.isEmpty && !desk.busy && desk.stored && !activity.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        !next.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && activity.utf16.count<=200 && next.utf16.count<=500 &&
        selection.length<=16000 && (ref.isEmpty || (checked==key && sourceView?.access=="project" && sourceView?.source==source))
    }
    var body:some View {
        Section {
            Text(note.title.noteTitle+" · Revision \(note.revision)").font(.headline)
            if let latest {Text("Replaces the place saved on "+latest.device+" · "+latest.at.asDate.formatted()).font(.caption)}
            if revision != note.revision || previous != latest?.id {Text("The saved place or note changed. Reopen it before saving.")}
            else {
                section
                references
                TextField("What were you working on?",text:$activity,axis:.vertical)
                TextField("Next action",text:$next,axis:.vertical)
                Button(previous==nil ? "Save across devices":"Replace saved place"){
                    Task {await save()}
                }.disabled(!valid)
            }
        }
        .onAppear {
            guard revision==0 else {return}
            revision=note.revision;previous=latest?.id
            if let cursor=desk.book.documentCursor?[note.id],let text=note.textBlock(cursor.block)?.text {
                block=cursor.block
                let range=cursor.selection.range(in:text)
                selection=Selection(start:range.location,length:range.length)
            } else if let first=paragraphs.first {
                block=first.key
                selection=desk.book.selections[note.id] ?? Selection()
            }
            if chosen != nil {ref="chosen"}
        }
        .task(id:key){
            feedback=[];sourceView=nil
            guard phase == .active,let owner=desk.account?.owner else {return}
            let requested=key
            let room=await desk.readShared(.init(action:"sharedContent",owner:owner,space:note.space,note:note.id))
            guard !Task.isCancelled,requested==key else {return}
            feedback=room?.room?.selected?.threads.filter{!$0.resolved && $0.anchor["detached"] != .bool(true)} ?? []
            if let source {
                let r=await desk.readBound(PlaceCall(action:"passage",owner:owner,space:note.space,source:source))
                guard !Task.isCancelled,requested==key else {return}
                sourceView=r?.passage
            }
            checked=requested
        }
    }
    @ViewBuilder private var section:some View {
        Picker("Section",selection:Binding(get:{block},set:{block=$0;selection=Selection()})) {
            ForEach(Array(paragraphs.enumerated()),id:\.offset) {index,b in
                Text("\(index+1) · "+String(b.bodyText.prefix(80))).tag(b.key)
            }
        }
        if let text=note.textBlock(block)?.text {
            PassageSelection(text:text,label:"Saved paragraph",range:$selection,allowCursor:true).id(block).frame(minHeight:110)
            Text(selection.length==0 ? "Cursor at \(selection.start)":"\(selection.length) characters selected").font(.caption)
            Button("Use full paragraph"){selection=Selection(start:0,length:text.utf16.count)}
            if selection.length>16000 {Text("Select up to 16,000 characters.")}
        }
    }
    @ViewBuilder private var references:some View {
        Picker("Task",selection:$task) {
            Text("None").tag("")
            ForEach(tasks){Text($0.title).tag($0.id)}
        }.onChange(of:task){ref=related != nil ? "task":chosen != nil ? "chosen":""}
        Picker("Open question",selection:$question) {
            Text("None").tag("")
            ForEach(annotations,id:\.key) {Text($0.bodyText).tag($0.key)}
            ForEach(feedback){Text($0.messages.first?.current ?? "Discussion").tag($0.id)}
        }
        if related != nil || chosen != nil {
            Picker("Source passage",selection:$ref) {
                Text("None").tag("")
                if chosen != nil {Text("Selected passage").tag("chosen")}
                if related != nil {Text("Linked task passage").tag("task")}
            }
        }
        if let sourceView,checked==key,phase == .active {
            PassageCard(desk:desk,space:note.space,passage:sourceView,controls:false)
        } else if !ref.isEmpty {Text("Checking source access…").font(.caption)}
    }
    private func save() async {
        guard valid,revision==note.revision,previous==latest?.id,let text=note.textBlock(block)?.text else {return}
        let range=selection.range(in:text)
        let kind=annotations.contains{$0.key==question} ? "annotation":"thread"
        let p=PlacePosition(note:note.id,revision:revision,block:block,start:range.location,end:NSMaxRange(range),source:source,
            task:task.isEmpty ? nil:task,question:question.isEmpty ? nil:["kind":kind,"id":question],activity:activity,next:next)
        let call=PlaceCall(action:"checkpoint",owner:desk.account?.owner,operation:newID(),space:note.space,previous:previous,position:p)
        if await desk.projectCall(call) != nil {desk.chosenPassage=nil;desk.panel = .places}
    }
}
