import SwiftUI
import UniformTypeIdentifiers

struct PassageSelection:UIViewRepresentable {
    let text:String
    let label:String
    @Binding var range:Selection
    var allowCursor=false
    func makeCoordinator()->Delegate {Delegate(range:$range,allowCursor:allowCursor)}
    func makeUIView(context:Context)->UITextView {
        let v=UITextView()
        v.isEditable=false
        v.isSelectable=true
        v.delegate=context.coordinator
        v.font=UIFont.preferredFont(forTextStyle:.body)
        v.adjustsFontForContentSizeCategory=true
        v.accessibilityLabel=label
        v.backgroundColor = .clear
        return v
    }
    func updateUIView(_ v:UITextView,context:Context) {
        if v.text != text {v.text=text}
        if allowCursor && v.selectedRange != range.range(in:text) {v.selectedRange=range.range(in:text)}
    }
    final class Delegate:NSObject,UITextViewDelegate {
        @Binding var range:Selection
        let allowCursor:Bool
        init(range:Binding<Selection>,allowCursor:Bool){_range=range;self.allowCursor=allowCursor}
        func textViewDidChangeSelection(_ textView:UITextView) {
            guard allowCursor || textView.selectedRange.length>0 else {return}
            range=Selection(start:textView.selectedRange.location,length:textView.selectedRange.length)
        }
    }
}
private struct SharedParagraphRow:View {
    let block:SharedRoom.Paragraph
    let revision:Int
    let relocate,editor:Bool
    let select:(SectionBlock)->Void
    let edit:()->Void
    @State private var selection=Selection()
    var body:some View {
        PassageSelection(text:block.text,label:"Saved paragraph",range:$selection)
            .frame(height:min(200,max(74,CGFloat(block.text.count/34+1)*27)))
        if let anchor=block.anchor(selection,revision:revision) {
            Button(relocate ? "Use new passage":"Use passage") {select(anchor)}
        }
        if let anchor=block.anchor(selection,revision:revision,whole:true) {
            Button("Use full paragraph") {select(anchor)}
        }
        if editor && !relocate {Button("Edit paragraph",action:edit)}
    }
}

struct FeedbackRoom:View {
    @Bindable var desk:Desk
    let account:Account
    let start:SharedTarget
    let back:()->Void
    let invite:(SharedTarget)->Void
    @Environment(\.scenePhase) private var phase
    @State private var room:SharedRoom?
    @State private var note:String?
    @State private var revision:Int?
    @State private var tick=0
    @State private var selectedFile:RoomFile?
    @State private var original:SavedOriginal?
    @State private var exporting=false
    @State private var selection:SectionBlock?
    @State private var relocate:Discussion?
    @State private var writing:Contribution?
    @State private var progress=true
    @State private var status=""
    private var target:SharedTarget {SharedTarget(space:start.space,note:note ?? start.note,access:start.access)}
    private var key:String {
        [target.note ?? "",String(revision ?? 0),String(tick),selectedFile?.id ?? "",String(phase == .active)].joined(separator:"/")
    }
    var body:some View {
        Group {
            Section {
                Button(start.access==nil ? "All feedback":"Shared with me",systemImage:"chevron.left",action:back)
                    .disabled(!desk.stored || desk.busy)
                if start.access==nil {Button("Share this note",systemImage:"person.badge.plus"){invite(target)}}
                Button("Refresh shared work",systemImage:"arrow.clockwise") {tick+=1}
                if !status.isEmpty {Text(status).foregroundStyle(.secondary)}
            }
            if let writing { proposal(writing) }
            if let room {
                if start.note==nil && room.items.count>1 {
                    Section(room.title) {
                        Picker("Shared note",selection:Binding(get:{note ?? ""},set:{id in
                            clear();note=id.isEmpty ? nil:id
                        })) {
                            Text("Choose a note").tag("")
                            ForEach(room.items) {n in Text(n.title.noteTitle).tag(n.id)}
                        }.disabled(writing != nil)
                    }
                }
                if let page=room.selected {
                    Section(room.role.capitalized+" · Revision "+String(page.revision)) {
                        Text(page.title.noteTitle).font(.system(.title2,design:.serif))
                        if let name=page.editedBy {Text("Edited by "+name).font(.footnote)}
                    }
                    if let selection,room.canSpeak {
                        if let relocate {moveQuestion(relocate,selection)}
                        else {FeedbackComposer(desk:desk,target:target,anchor:selection,owner:room.role=="owner") {
                            saved("Question attached.")
                        } cancel:{self.selection=nil}}
                    } else if writing==nil {
                        material(room,page)
                    }
                }
            } else if progress {ProgressView("Checking access…")}
            else {
                Text("Check your connection or current permission to reopen this note.")
                if selectedFile != nil {Button("Close file"){selectedFile=nil}}
            }
        }
        .privacySensitive()
        .task(id:key) {await poll()}
        .fileExporter(isPresented:$exporting,document:original,
                      contentType:UTType(mimeType:room?.source?.meta.mime ?? "") ?? .data,
                      defaultFilename:room?.source?.meta.name) { outcome in
            if case .failure=outcome {status="Could not save the original. Please try again."}
            original=nil
        }
    }
    private func clear() {
        room=nil;revision=nil;status="";selection=nil;relocate=nil;selectedFile=nil
    }
    private func saved(_ message:String) {
        status=message;selection=nil;relocate=nil;tick+=1
    }
    private func poll() async {
        guard phase == .active else {
            if start.access != nil {room=nil;selection=nil;relocate=nil;original=nil}
            return
        }
        progress=true
        while !Task.isCancelled {
            let query=target.call(account.owner,revision,selectedFile?.reference(false))
            let value=await desk.readShared(query)?.room
            guard !Task.isCancelled else {return}
            progress=false
            if value==nil {selection=nil;relocate=nil;original=nil}
            if let value,value.items.count==1,target.note==nil {
                note=value.items[0].id
                return
            }
            room=value
            do {try await Task.sleep(for:.seconds(5))} catch {return}
        }
    }
    @ViewBuilder private func material(_ r:SharedRoom,_ p:SharedRoom.Page)->some View {
        if p.versions.count>1 {
            Picker("Note version",selection:Binding(get:{revision ?? p.latest},set:{n in
                clear();revision=n==p.latest ? nil:n
            })) {
                ForEach(p.versions,id:\.self){Text("Revision "+String($0)).tag($0)}
            }
        }
        if r.canSpeak {
            Section {
                Text(relocate==nil ? "Select words or use a full paragraph.":"Select a new passage for this question.")
                if relocate != nil {Button("Cancel move"){relocate=nil}}
            }
        }
        ForEach(p.blocks) {block in
            Section {
                if block.kind=="text" && r.canSpeak {
                    SharedParagraphRow(block:block,revision:p.revision,relocate:relocate != nil,editor:r.role=="editor",
                        select:{selection=$0},edit:{
                            guard let access=target.access else {return}
                            writing=Contribution(owner:account.owner,device:account.device,space:r.space,
                                note:p.id,block:block.id,access:access,base:p.revision)
                        }).id(block.id+String(p.revision))
                } else {Text(block.text).textSelection(.enabled)}
            }
        }
        ForEach(p.sheets.indices,id:\.self) {index in
            let item=p.sheets[index]
            if let bytes=Data(base64Encoded:item.preview),let image=UIImage(data:bytes) {
                Image(uiImage:image).resizable().scaledToFit().accessibilityLabel(item.label)
            }
        }
        sources(r,p)
        if let requested=desk.focusedDiscussion {
            if let topic=p.threads.first(where:{$0.id==requested}) {
                Section("Linked discussion") {
                    ThreadRow(desk:desk,target:target,room:r,thread:topic,move:{relocate=topic},refresh:saved)
                }
            } else {Text("This discussion is no longer available.")}
        }
        ForEach(p.threads.filter{$0.id != desk.focusedDiscussion}) {t in
            ThreadRow(desk:desk,target:target,room:r,thread:t,move:{relocate=t},refresh:saved)
        }
        if p.threads.isEmpty && p.revision==p.latest {Text("No discussions here yet.").foregroundStyle(.secondary)}
    }
    @ViewBuilder private func sources(_ r:SharedRoom,_ p:SharedRoom.Page)->some View {
        if p.hidden>0 {Text("One or more sources are outside this invitation.")}
        if !p.attachments.isEmpty {
            Section("Files") {
                ForEach(p.attachments){file in
                    Button(file.name+" · Revision "+file.revision){selectedFile=file}
                }
                if let selectedFile,let data=r.source,data.meta.id==selectedFile.id {
                    if let picture=data.image {Image(uiImage:picture).resizable().scaledToFit()}
                    ForEach(Array((data.details?.locations ?? []).enumerated()),id:\.offset) {_,line in
                        Text(line.label+" · "+line.text).textSelection(.enabled)
                    }
                    if p.downloads {
                        Button("Download original") {Task {await download(selectedFile)}}
                    }
                    Button("Close file"){self.selectedFile=nil}
                }
            }
        }
    }
    private func download(_ file:RoomFile) async {
        let query=target.call(account.owner,revision,file.reference(true))
        guard let result=await desk.projectCall(query)?.room?.source,
              selectedFile?.id==file.id,phase == .active,result.meta.id==file.id,
              let body=result.data,let data=Data(base64Encoded:body),result.meta.verify(data) else {
            tick+=1;return
        }
        original=SavedOriginal(data:data);exporting=true
    }
    @ViewBuilder private func moveQuestion(_ thread:Discussion,_ anchor:SectionBlock)->some View {
        Section("Reattach question") {
            Text(anchor["quote"]?.string ?? "")
            Button("Confirm new passage") {
                Task {
                    let c=target.command("reattach",["thread":.string(thread.id),"version":.int(thread.version),"anchor":.object(anchor)])
                    if await desk.collaborate(c) {saved("Question reattached.")}
                }
            }.disabled(desk.busy)
            Button("Change selection"){selection=nil}
        }
    }
    @ViewBuilder private func proposal(_ item:Contribution)->some View {
        Section("Replace paragraph · Revision "+String(item.base)) {
            Text("Only your own words are saved on this device. Sending checks permission again.")
            TextField("Proposed paragraph",text:Binding(get:{writing?.text ?? ""},set:{text in
                guard var proposal=writing,text.utf16.count<=100_000 else {return}
                proposal.text=text;writing=proposal;desk.keepProposal(proposal)
            }),axis:.vertical).disabled(desk.busy)
            if !item.text.isEmpty && desk.stored {Text("Saved on this device").font(.caption)}
            Button("Send edit") {Task {if await desk.sendProposal(item) {writing=nil;tick+=1}}}
                .disabled(item.text.isEmpty || room==nil || !desk.stored || desk.busy)
            Button("Keep on this device"){writing=nil;back()}.disabled(!desk.stored || desk.busy)
            Button("Discard draft",role:.destructive) {if desk.keepProposal(item,remove:true) {writing=nil}}
        }
    }
}
