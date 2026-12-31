import AVFAudio
import SwiftUI
import UniformTypeIdentifiers

struct SourceList:View {
    @Bindable var desk:Desk
    let space:Space
    @State private var query=""
    var files:[FileInfo] {
        (desk.account?.library?.files ?? []).filter {$0.space==space.id && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))}
    }
    var body:some View {
        Section(space.title) {
            SourceImportButton(desk:desk,space:space,previous:nil)
            if desk.account?.availableBoxes.isEmpty==false ||
                desk.account?.library?.box?.contains(where:{$0.space==space.id})==true {
                NavigationLink("Box sources") {BoxSources(desk:desk,space:space)}
            }
            if files.isEmpty && query.isEmpty {
                Text("Keep the original and add a revision whenever the file changes.").foregroundStyle(.secondary)
            } else {
                TextField("Find a file by name",text:$query)
            }
        }
        ForEach(files) { item in
            NavigationLink {
                SourceReader(desk:desk,space:space,file:item.file,initial:item.revision,digest:item.digest)
            } label:{
                Label {
                    VStack(alignment:.leading,spacing:5) {
                        Text(item.name)
                        Text("\(item.source) · Revision \(item.revision) · \(item.size)").font(.caption).foregroundStyle(.secondary)
                    }
                } icon:{Image(systemName:item.icon)}
            }.accessibilityIdentifier("Open file "+item.name)
        }
    }
}

private struct SourceImportButton:View {
    @Bindable var desk:Desk
    let space:Space
    let previous:FileInfo?
    var received:((String)->Void)?
    @State private var chooser=false
    @State private var pending:PickedSource?
    @State private var encoding="auto"
    @State private var error=""
    @State private var reading=false
    private var allowsText:Bool {
        ["txt","md","markdown","csv"].contains((pending?.name as NSString?)?.pathExtension.lowercased() ?? "")
    }
    var body:some View {
        Group {
            if let draft=pending {
                Text(draft.name).font(.headline)
                Text("\(ByteCountFormatter.string(fromByteCount:Int64(draft.bytes.count),countStyle:.file)) · Save the original in \(space.title).")
                if let previous {Text("Adds a revision to \(previous.name). Existing references keep their version.")}
                if allowsText {
                    Picker("Text encoding",selection:$encoding) {
                        Text("Detect").tag("auto")
                        ForEach(["utf-8","utf-16le","utf-16be","windows-1252"],id:\.self) {Text($0.uppercased()).tag($0)}
                    }.disabled(desk.busy)
                }
                Button("Confirm import") { Task {await upload(draft)} }.disabled(desk.busy)
                Button("Cancel import",role:.cancel) { pending=nil;error="" }.disabled(desk.busy)
            } else if reading {
                ProgressView("Reading file")
            } else {
                Button(previous==nil ? "Import file":"Add revision",systemImage:"square.and.arrow.down") {
                    error="";chooser=true
                }.disabled(desk.busy)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.secondary) }
        }
        .fileImporter(isPresented:$chooser,allowedContentTypes:PickedSource.types) { result in
            guard let url=try? result.get() else {error="Couldn’t open this file. Choose a downloaded copy.";return}
            reading=true
            Task {
                defer {reading=false}
                do {
                    pending=try await Task.detached {try PickedSource.read(url)}.value
                    encoding="auto"
                } catch {
                    self.error=(error as? PickedSource.Problem ?? .unreadable).localizedDescription
                }
            }
        }
    }
    private func upload(_ draft:PickedSource) async {
        guard let owner=desk.account?.owner else {return}
        error=""
        let call=draft.call(owner:owner,space:space.id,previous:previous,encoding:encoding)
        guard let receipt=await desk.projectCall(call)?.receipt,receipt.file==call.file,let revision=receipt.fileRevision else {
            error=desk.message.isEmpty ? "Import unconfirmed. Retry this file.":desk.message
            return
        }
        pending=nil
        received?(revision)
    }
}

struct SourceReader:View {
    @Bindable var desk:Desk
    let space:Space
    let file,initial,digest:String
    @Environment(\.dismiss) private var dismiss
    @State private var selection:String?
    @State private var content:FileViewData?
    @State private var error=""
    @State private var query=""
    @State private var retry=0
    @State private var player:AVAudioPlayer?
    @State private var original:SavedOriginal?
    @State private var export=false
    @State private var working=false
    @State private var status=""
    @State private var page=""
    @State private var attempt:FileCall?
    var revision:String {selection ?? initial}
    private var latest:FileInfo? {
        guard !desk.locked,let account=desk.account,account.owner==desk.session?.owner,
              account.spaces.contains(where:{$0.id==space.id}) else {return nil}
        return account.library?.files?.first{$0.space==space.id && $0.file==file}
    }
    var accessible:Bool {latest != nil}
    @ViewBuilder private func comparison(_ content:FileViewData) ->some View {
        if let latest,let target=EvidenceFile(latest,space:space.id,in:desk.account),
           let other=content.versions.first(where:{$0.revision != latest.revision &&
               (revision==latest.revision || $0.revision==revision)}),other.readableBrief {
            NavigationLink {
                CompareSources(desk:desk,target:target,revision:other.revision,digest:other.digest)
            } label:{
                VStack(alignment:.leading,spacing:4) {
                    Text("Compare revisions")
                    Text("v"+other.revision+" → v"+latest.revision).font(.caption).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("Compare revisions").disabled(desk.offline || working)
        }
    }
    private func metadata(_ content:FileViewData)->some View {
        let meta=content.meta
        return Section {
            Text(meta.name).font(.title3)
            Text("\(meta.source) · Revision \(meta.revision) · \(meta.size)").foregroundStyle(.secondary)
            Text(meta.date.formatted()).font(.caption)
            if content.versions.count>1 {
                Picker("Version",selection:Binding(get:{revision},set:{selection=$0})) {
                    ForEach(content.versions) {v in Text("\(v.name) · Revision \(v.revision)").tag(v.revision)}
                }.disabled(working || desk.busy)
            }
            comparison(content)
            if latest==meta,let target=EvidenceFile(meta,space:space.id,in:desk.account),
               let finding=SourceFinding(target,in:desk.book) {
                NavigationLink("Write a finding") {WriteFinding(desk:desk,finding:finding)}
                    .disabled(working || desk.offline || desk.busy)
            }
            if let image=content.image {
                Image(uiImage:image).resizable().scaledToFit().accessibilityLabel(meta.kind=="pdf" ? "First page":"Photo preview")
            }
            if let duration=content.details?.duration {
                Text(String(format:"%.1f seconds",duration))
                if let player {
                    Button("Play recording",systemImage:"play") { player.play() }
                    Button("Pause recording",systemImage:"pause") { player.pause() }
                } else {
                    Button("Play recording",systemImage:"play") {retrieve(meta,play:true)}.disabled(working)
                }
            }
            if desk.schedule != nil,meta.readableBrief,latest==meta && content.versions.first==meta {
                Button("Prepare a session",systemImage:"calendar.badge.clock") {desk.sessions(file:meta.id)}
            }
            if meta.kind=="pdf",meta.provider=="local",desk.book.studyScope==meta.space {
                Button("Study this PDF",systemImage:"rectangle.split.2x1") {desk.showSource(StudySource(meta))}
            }
            Button("Verify original",systemImage:"checkmark.shield") {retrieve(meta,play:false,check:true)}.disabled(working)
            Button("Save original to Files",systemImage:"square.and.arrow.down") {retrieve(meta,play:false)}.disabled(working)
            if meta.provider=="local",latest==meta && content.versions.first==meta {
                SourceImportButton(desk:desk,space:space,previous:meta) {version in selection=version}
            }
            if working {ProgressView("Checking original")}
            if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
        }
    }
    private var form:some View {
        Form {
            if !accessible {Text("This source is unavailable. Access may have ended.")}
            else if !error.isEmpty {
                Text(error)
                Button("Retry") {retry+=1}
            } else if let content,content.meta.revision==revision {
                let meta=content.meta
                metadata(content)
                if let note=desk.book.current,note.space==space.id {
                    attachSection(meta,note)
                }
                details(content)
            } else { ProgressView("Opening this revision") }
        }
    }
    private var versionID:String {
        [desk.account?.owner,desk.account?.device,latest?.id,latest?.digest,revision,String(retry)].compactMap{$0}.joined(separator:"/")
    }
    private func loadVersion() async {
        guard accessible else {return}
        player?.stop();player=nil;original=nil;status="";error="";query="";page="";content=nil;attempt=nil
        let requested=revision,scope=versionID
        let loaded=await desk.readFile(space.id,file,requested)
        guard !Task.isCancelled,scope==versionID else {return}
        guard let loaded,let latest,loaded.meta.provider==latest.provider,
              loaded.versions.contains(loaded.meta),loaded.versions.contains(latest),
              requested != initial || digest.isEmpty || loaded.meta.digest==digest else {
            error=desk.message.isEmpty ? "This exact version isn’t available. Check your connection and access.":desk.message
            return
        }
        content=loaded
    }
    var body:some View {
        form
        .navigationTitle("Source").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement:.topBarLeading) {
                Button("Back",systemImage:"chevron.left") {dismiss()}.accessibilityLabel("Back from source")
            }
        }
        .task(id:versionID) {await loadVersion()}
        .onChange(of:accessible) {if !accessible {player?.stop();player=nil;content=nil;original=nil}}
        .onDisappear {player?.stop()}
        .fileExporter(isPresented:$export,document:original,
                      contentType:UTType(mimeType:content?.meta.mime ?? "") ?? .data,
                      defaultFilename:content?.meta.name) { result in
            if case .failure=result {status="The original is unchanged. Choose a destination and retry."}
            original=nil
        }
    }
    @ViewBuilder private func details(_ item:FileViewData)->some View {
        Section("Searchable content") {
            Text(item.meta.searchable)
            if let encoding=item.details?.encoding {Text(encoding.uppercased()).font(.caption)}
            if let headers=item.details?.headers {Text(headers.joined(separator:" · ")).font(.headline)}
            if let rows=item.details?.locations,!rows.isEmpty {
                TextField("Find a passage",text:$query)
                ForEach(rows.indices.filter {query.isEmpty || rows[$0].text.localizedCaseInsensitiveContains(query)},id:\.self) { index in
                    let row=rows[index]
                    VStack(alignment:.leading,spacing:5) {
                        Text([row.label,row.heading].compactMap{$0}.joined(separator:" · ")).foregroundStyle(.secondary).font(.caption)
                        Text(row.text.isEmpty && item.meta.kind=="pdf" ? "No embedded text":row.text).textSelection(.enabled)
                    }
                }
            }
        }
    }
    @ViewBuilder private func attachSection(_ info:FileInfo,_ note:Note)->some View {
        Section("In \(note.title)") {
            if desk.book.local != nil {
                Text("Save this note before attaching a file.")
            } else if note.blocks.contains(where:{$0.sourceReference?.id==info.id}) {
                Label("Attached to note",systemImage:"checkmark")
            } else {
                if info.kind=="photo",let pages=note.pages,!pages.isEmpty {
                    Picker("Placement",selection:$page) {
                        Text("After the text").tag("")
                        ForEach(pages) {Text($0.title).tag($0.id)}
                    }.disabled(desk.busy || attempt != nil)
                }
                Button(attempt==nil ? "Attach to note":"Retry attachment",systemImage:"paperclip") {
                    let call=attempt ?? FileCall(action:"attachSource",owner:desk.account?.owner,space:space.id,
                        file:file,operation:newID(),revision:revision,note:note.id,block:newID(),page:page.isEmpty ? nil:page,base:note.revision)
                    attempt=call
                    Task {
                        if let response=await desk.projectCall(call) {
                            attempt=nil
                            status=response.receipt?.decision==nil ? "Attached this revision.":"Attached. Review the suggestion in Review & alerts."
                        } else {status=desk.message}
                    }
                }.disabled(desk.busy)
            }
        }
    }
    private func retrieve(_ info:FileInfo,play:Bool,check:Bool=false) {
        working=true;status=""
        Task {
            defer {working=false}
            let loaded=await desk.readFile(space.id,file,info.revision,include:"original")
            guard accessible,revision==info.revision,content?.meta==info,let bytes=loaded?.original,loaded?.meta.digest==info.digest else {
                status="Couldn’t verify this version. Check your connection and retry."
                return
            }
            if check {status="Verified original · Revision "+info.revision;return}
            if play {
                do {
                    let audio=try AVAudioPlayer(data:bytes)
                    guard audio.play() else {throw PickedSource.Problem.unreadable}
                    player=audio
                } catch {status="This recording can’t play here. Save the original to open in another app."}
            } else {original=SavedOriginal(data:bytes);export=true}
        }
    }
}
