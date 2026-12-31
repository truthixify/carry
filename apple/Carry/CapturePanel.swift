import SwiftUI
import PencilKit
import UniformTypeIdentifiers
import PhotosUI
import ImageIO

struct CaptureTaskPicker:View {
    let account:Account
    let space:String
    @Binding var task:String
    var body:some View {
        let tasks=(account.spaces.first(where:{$0.id==space})?.details.tasks ?? []).filter { item in
            item.note==nil || account.notes.contains { $0.id==item.note && $0.space==space }
        }
        Group {
            if !tasks.isEmpty || !task.isEmpty {
                Picker("Attach to task",selection:$task) {
                    Text("No task").tag("")
                    if !task.isEmpty && !tasks.contains(where:{$0.id==task}) {
                        Text("Unavailable · choose again").tag(task)
                    }
                    ForEach(tasks){item in Text(item.title).tag(item.id)}
                }
            }
        }
    }
}

extension AccountPreferences {
    func captureTerm(_ value:String)->String {
        switch value {
        case "photo","audio","file","text","link","drawing","camera","microphone","shared","picked","typed","pasted","ink":
            return label(value.capitalized)
        default:return value
        }
    }
    func captureTime(_ instant:Int64)->String {
        date(instant.asDate)+" · "+time(instant.asDate)
    }
}

struct CapturePanel:View {
    @Bindable var desk:Desk
    let account:Account
    @State private var filter=""
    private var region:AccountPreferences {desk.book.region}
    private func matches(_ item:CaptureMeta)->Bool {
        if filter.isEmpty {return true}
        let fields=[item.title,item.name ?? "",item.kind,item.origin,region.captureTerm(item.kind),region.captureTerm(item.origin)]
        return fields.joined(separator:" ").localizedCaseInsensitiveContains(filter)
    }
    private var recent:[CaptureMeta] {
        (account.library?.captures ?? []).filter{ c in c.note != nil && account.notes.contains{$0.id==c.note} }
    }
    var body:some View {
        Section {
            Button("Files, camera & voice",systemImage:"waveform.badge.plus") {desk.panel = .intake}
        }
        CaptureComposer(desk:desk,account:account)
        if !desk.book.clips.isEmpty {
            Section("On this device") {
                ForEach(desk.book.clips.reversed()) { item in
                    NavigationLink {
                        LocalClip(desk:desk,item:item)
                    } label:{
                        VStack(alignment:.leading) {
                            Text(item.title).lineLimit(2)
                            Text(region.label(item.problem ?? (account.device==item.device ? "Saved here · Waiting for sync":"Paused · Review before sending")))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Retry sync"){Task {await desk.refresh()}}.disabled(desk.busy)
            }
        }
        Section {
            if !desk.visibleClips.isEmpty {TextField("Filter by title, type or origin",text:$filter)}
            ForEach(desk.visibleClips.filter(matches)) { item in
                NavigationLink {
                    ClipReader(desk:desk,item:item)
                } label:{
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.title).lineLimit(2)
                        Text([region.label("Synced"),region.captureTerm(item.kind),region.captureTerm(item.origin),item.device].joined(separator:" · ")).font(.caption)
                        Text(region.captureTime(item.capturedAt)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if desk.visibleClips.isEmpty {Text("Your inbox is empty.").foregroundStyle(.secondary)}
        } header:{Text("Unfiled · Only you")}
          footer:{Text("Unfiled items stay out of project search, sharing and assistant answers.")}
        if !recent.isEmpty {
            Section("Recently filed") {
                ForEach(recent.prefix(6)) { item in
                    if let note=desk.book.note(item.note) {
                        Button {desk.openSection(note:note.id)} label:{
                            VStack(alignment:.leading) {
                                Text(note.title.noteTitle)
                                Text(region.captureTerm(item.origin)+" · "+region.captureTime(item.capturedAt)).font(.caption)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct CaptureComposer:View {
    @Bindable var desk:Desk
    let account:Account
    @State private var mode="Text"
    @State private var title=""
    @State private var words=""
    @State private var url=""
    @State private var attachmentTask=""
    @State private var destination=""
    @State private var failure=""
    @State private var notice=""
    @State private var chooser=false
    @State private var preparing=false
    @State private var drawn=false
    @State private var paper=InkPage()
    @State private var tools=InkTools()
    @State private var file:PickedSource?
    @State private var photo:PhotosPickerItem?
    var enabled:Bool {
        guard !preparing,!desk.busy,desk.stored,title.utf16.count<=200,words.utf16.count<=100_000,
              destination.isEmpty || account.spaces.contains(where:{$0.id==destination}) else {return false}
        switch mode {
        case "File":return file != nil
        case "Ink":return drawn
        case "Link":return CaptureBody(kind:"link",text:words,url:url).supported
        default:return !words.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
    }
    var body:some View {
        Section {
            Picker("Capture type",selection:$mode) {
                ForEach(["Text","Link","File","Ink"],id:\.self){Text($0)}
            }.pickerStyle(.segmented)
            TextField("Title (optional)",text:$title)
            if mode=="Link" {
                TextField("Link",text:$url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            if mode=="File" {chooseFile}
            if mode=="Ink" {ink}
            TextField(mode=="Text" ? "Capture text":"Add a note (optional)",text:$words,axis:.vertical)
                .lineLimit(2...6).accessibilityIdentifier("Capture text")
            Picker("Save to",selection:$destination) {
                Text("Unfiled · Only you").tag("")
                ForEach(account.spaces) {s in Text(s.display(in:account.spaces)).tag(s.id)}
            }
            .onChange(of:destination){attachmentTask=""}
            CaptureTaskPicker(account:account,space:destination,task:$attachmentTask)
            Button(destination.isEmpty ? "Save unfiled":"Save to project") {Task {await save()}}.disabled(!enabled)
            if !failure.isEmpty {Text(failure).foregroundStyle(.secondary)}
            if !notice.isEmpty {Text(notice).font(.callout)}
        }.disabled(preparing)
        .onChange(of:mode){notice="";failure=""}
    }
    private var ink:some View {
        Group {
            HStack {
                Picker("Tool",selection:$tools.tool) {ForEach(InkTool.allCases,id:\.self){Text($0.rawValue)}}
                Button("Undo",systemImage:"arrow.uturn.backward"){tools.surface?.undo()}.disabled(!tools.canUndo).labelStyle(.iconOnly).buttonStyle(.borderless)
                Button("Redo",systemImage:"arrow.uturn.forward"){tools.surface?.redo()}.disabled(!tools.canRedo).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            Toggle("Draw with a finger",isOn:$tools.finger)
            PencilCanvas(page:paper,tools:tools,region:desk.book.region){value in
                paper.drawing=value
                drawn=(try? PKDrawing(data:value).strokes.isEmpty)==false
            }.frame(height:420).listRowInsets(EdgeInsets())
        }
    }
    @ViewBuilder private var chooseFile:some View {
        Button("Photo, document or audio from Files") {failure="";chooser=true}
            .fileImporter(isPresented:$chooser,allowedContentTypes:PickedSource.types) { result in
                guard let url=try? result.get() else {return}
                preparing=true;file=nil
                Task {
                    defer {preparing=false}
                    do {file=try await Task.detached {try PickedSource.read(url)}.value}
                    catch {failure=(error as? PickedSource.Problem ?? .unreadable).localizedDescription}
                }
            }
        PhotosPicker(selection:$photo,matching:.images,preferredItemEncoding:.compatible) {
            Label("Choose from Photos",systemImage:"photo")
        }.onChange(of:photo) {
            guard let photo else {return}
            failure="";file=nil;preparing=true
            Task {
                defer {preparing=false;self.photo=nil}
                do {
                    guard let data=try await photo.loadTransferable(type:Data.self) else {throw PickedSource.Problem.unreadable}
                    guard data.count<=PickedSource.limit else {throw PickedSource.Problem.size}
                    guard let image=CGImageSourceCreateWithData(data as CFData,nil),let type=CGImageSourceGetType(image),
                          let ext=UTType(type as String)?.preferredFilenameExtension,PickedSource.extensions.contains(ext)
                    else {throw PickedSource.Problem.type}
                    file=PickedSource(name:"Photo."+ext,bytes:data)
                } catch {failure=(error as? PickedSource.Problem ?? .unreadable).localizedDescription}
            }
        }
        if let file {Text(file.name).lineLimit(2)}
        Text("Up to 8 MB. Photos may send a compatible copy. Choose Files to preserve an exact original.").font(.caption)
    }
    private func save() async {
        guard enabled else {return}
        preparing=true;failure="";notice=""
        defer {preparing=false}
        var body=CaptureBody(kind:"text",text:words)
        var origin="typed"
        if mode=="File",let file {
            body=CaptureBody(kind:"file",text:words,original:.init(name:file.name,bytes:file.bytes.count,data:file.bytes,sha256:file.bytes.sha256))
            origin="picked"
        } else if mode=="Ink" {
            var value=paper
            do {value.preview=try await InkRenderer.shared.preview(value)}
            catch {failure="Could not prepare this page. Keep your drawing open and try again.";return}
            body=CaptureBody(kind:"ink",text:words,sheet:value);origin="drawing"
        } else if mode=="Link" {body=CaptureBody(kind:"link",text:words,url:url)}
        let item=QueuedClip(account:account,title:title,origin:origin,body:body,space:destination.isEmpty ? nil:destination,task:attachmentTask.isEmpty ? nil:attachmentTask)
        guard desk.queueClip(item) else {failure="Not saved. Keep this capture open and retry.";return}
        title="";words="";url="";file=nil;paper=InkPage();drawn=false;mode="Text"
        await desk.sendClip(item)
        notice=desk.book.clips.contains{$0.id==item.id} ? "Saved here · Check sync.":destination.isEmpty ? "Saved in your inbox.":"Filed in the project."
    }
}

private struct CapturePreview:View {
    let value:CaptureBody
    @State private var export=false
    @State private var failed=false
    var body:some View {
        if !value.text.isEmpty {Text(value.text).textSelection(.enabled)}
        if let link=value.url {Text(link).textSelection(.enabled)}
        if let page=value.sheet,let image=UIImage(data:page.preview) {
            Image(uiImage:image).resizable().scaledToFit().accessibilityLabel("Handwritten page")
        }
        if let f=value.original {
            if let image=UIImage(data:f.data) {
                Image(uiImage:image).resizable().scaledToFit().accessibilityLabel(f.name)
            }
            Text(f.name+" · "+ByteCountFormatter.string(fromByteCount:Int64(f.bytes),countStyle:.file))
            Button("Save original") {export=true}
                .fileExporter(isPresented:$export,document:SavedOriginal(data:f.data),contentType:.data,defaultFilename:f.name) {
                    if case .failure=$0 {failed=true}
                }
            if failed {Text("Couldn’t write a copy. Choose another location.")}
        }
    }
}

struct LocalClip:View {
    @Bindable var desk:Desk
    let item:QueuedClip
    @State private var confirm=false
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        Form {
            if !desk.locked,item.valid(for:desk.account?.owner),
               let current=desk.book.clips.first(where:{$0.id==item.id && $0.call.operation==item.call.operation}) {
                Section {
                    if let c=current.call.command,let b=c.body {
                        Text(desk.book.region.captureTerm(c.origin ?? "Capture")+" · "+(c.capturedAt.map(desk.book.region.captureTime) ?? "")).font(.caption)
                        CapturePreview(value:b)
                    }
                }
                if let failure=current.problem {Text(desk.book.region.label(failure))}
                if desk.book.captureDestinationAvailable(current) {
                    Button(desk.book.region.label(current.device==desk.account?.device ? "Retry capture":"Send from this sign-in")) {
                        Task {await desk.sendClip(current)}
                    }.disabled(desk.busy || !desk.stored)
                } else {
                    Label("The original project or task is unavailable. Keep the local copy and check access.",systemImage:"lock")
                    if current.call.command?.body?.original != nil {
                        Text("Use Save original to keep a separate file. This leaves the waiting upload unchanged.").font(.footnote)
                    }
                    Button("Check project access"){Task {await desk.refresh()}}.disabled(desk.busy || !desk.stored)
                }
                let linked=desk.book.spare.pending.contains{$0.clip==item.id}
                if linked {Text("An answer depends on this recording. Review it in Spare Five first.").font(.footnote)}
                Button("Remove this device copy",role:.destructive){confirm=true}
                    .disabled(desk.busy || linked).confirmationDialog("Remove this device copy? An accepted copy may remain on the service.",isPresented:$confirm,titleVisibility:.visible) {
                        Button("Remove from this device",role:.destructive){desk.forgetClip(item);dismiss()}
                    }
            } else {Text("This capture is no longer waiting. Check your inbox or project.")}
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
        }.navigationTitle("Local capture")
    }
}

private struct ClipReader:View {
    @Bindable var desk:Desk
    private var region:AccountPreferences {desk.book.region}
    let item:CaptureMeta
    @State private var clip:ClipViewData?
    @State private var destination=""
    @State private var attachmentTask=""
    @State private var version=""
    @State private var confirm=false
    @State private var loading=true
    @State private var attempt=0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var key:String {(desk.account?.cursor ?? "")+"-"+String(attempt)}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if !desk.visibleClips.contains(where:{$0.id==item.id}) {
                Text("This item was filed or removed. Check your project.")
            } else if let clip,clip.meta.id==item.id,version==key,phase == .active {
                Section {
                    Text(item.title).font(.headline)
                    Text(region.captureTerm(item.origin)+" · "+region.captureTime(item.capturedAt)).font(.caption)
                    CapturePreview(value:clip.body)
                }
                Picker("File in",selection:$destination) {
                    Text("Choose a project").tag("")
                    ForEach(desk.account?.spaces ?? []){s in Text(s.display(in:desk.account?.spaces ?? [])).tag(s.id)}
                }
                .onChange(of:destination){attachmentTask=""}
                if let account=desk.account {CaptureTaskPicker(account:account,space:destination,task:$attachmentTask)}
                Button("File in project"){Task {await change(.init(kind:"file",space:destination,task:attachmentTask.isEmpty ? nil:attachmentTask))}}
                    .disabled(destination.isEmpty || desk.busy)
                Button("Delete capture",role:.destructive){confirm=true}.disabled(desk.busy)
                    .confirmationDialog("Delete this item on every device?",isPresented:$confirm,titleVisibility:.visible) {
                        Button("Delete permanently",role:.destructive){Task {await change(.init(kind:"delete"))}}
                    }
            } else if loading {ProgressView("Opening…")}
            else {Button("Retry"){attempt+=1}}
        }
        .navigationTitle("Unfiled")
        .task(id:key+(phase == .active ? "active":"inactive")){
            clip=nil
            guard phase == .active,let a=desk.account else {return}
            let identity=key
            loading=true
            let result=await desk.readBound(ClipCall(action:"readClip",owner:a.owner,clip:item.id))
            guard !Task.isCancelled else {return}
            version=identity;clip=result?.clip;loading=false
        }
    }
    private func change(_ command:ClipCall.Command) async {
        let c=ClipCall(owner:desk.account?.owner,operation:newID(),clip:item.id,command:command)
        guard let r=await desk.projectCall(c),r.receipt?.clip==item.id else {return}
        if let note=r.receipt?.note {desk.openSection(note:note)}
        else {dismiss()}
    }
}
