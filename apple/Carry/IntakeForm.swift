import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct IntakeForm:View {
    @Bindable var desk:Desk
    @State private var choose=false
    @State private var photo:PhotosPickerItem?
    @State private var scanner=false
    @State private var voice=VoiceCapture()
    @State private var working=false
    @State private var message=""
    @State private var items:[DeviceInbox.Item]=[]
    @State private var unavailable=0
    @State private var unfinished:[URL]=[]
    @State private var picked:DeviceInbox.Item?
    @State private var discard:URL?
    @State private var reviewing:DeviceInbox.Item?
    @Environment(\.scenePhase) private var phase
    private var inbox:DeviceInbox {desk.inboxFiles}

    @ViewBuilder private var contents:some View {
        if !desk.message.isEmpty || !desk.stored {Section {Notice(desk:desk)}}
        Section {
            if !message.isEmpty {Text(message).foregroundStyle(.secondary)}
            if working {ProgressView("Keeping a local copy…")}
            if !voice.inProgress {
                Button("Type a note",systemImage:"square.and.pencil") {desk.panel=nil;desk.new(in:desk.space)}
                    .disabled(!desk.stored)
                Button("Open a file",systemImage:"folder") {choose=true}
                PasteButton(payloadType:String.self) {values in
                    guard let value=values.first,!desk.locked else {return}
                    do {
                        picked=try inbox.keepShare(IncomingShare.words(value))
                        message="";reload()
                    } catch {message=(error as? IncomingShare.Problem)?.localizedDescription ?? "Couldn’t keep this selection. Check device storage."}
                }.accessibilityLabel("Paste text or link")
                if ShareDrop.configured != nil {
                    Text("You can also choose Carry in the share sheet of another app. Review incoming items here before sending them.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                PhotosPicker(selection:$photo,matching:.images,preferredItemEncoding:.compatible) {
                    Label("Choose a photo",systemImage:"photo")
                }
                Button("Scan a page",systemImage:"doc.viewfinder") {Task {await scan()}}
            }
        } footer:{ Text("New files stay on this device until you choose where to send them. Up to 8 MB each.") }
        .disabled(working)
        Section {
            if voice.waiting {ProgressView("Checking microphone access…")}
            else if voice.recording || voice.paused {
                Label((voice.recording ? "Recording · ":"Paused · ")+voice.duration,systemImage:voice.recording ? "waveform":"pause")
                    .font(.title2.monospacedDigit()).foregroundStyle(voice.recording ? Color.red:Color.primary)
                Button(voice.recording ? "Pause":"Resume") {if voice.recording {voice.pause()} else {voice.resume()}}
                Button("Stop and review") {voice.stop();reload()}
                Button("Discard recording",role:.destructive) {voice.pause();discard=voice.location}
            } else if voice.location==nil {
                Button("Record voice note",systemImage:"mic") {Task {await voice.begin(in:inbox)}}
                    .disabled(working)
            }
            if !voice.reason.isEmpty {Text(voice.reason).foregroundStyle(.secondary)}
            if let available=inbox.available {
                Text(ByteCountFormatter.string(fromByteCount:available,countStyle:.file)+" available · 10 minutes per clip")
                    .foregroundStyle(.secondary).font(.footnote)
            }
        } header:{Text("Voice")} footer:{Text("Closing, locking or changing audio routes stops the recording. Review the clip here when you return.")}
        ForEach(unfinished,id:\.self){url in
            Section("Unfiled recording") {
                ListenToClip(url:url)
                Button("Keep on this device") {
                    do {
                        guard try !desk.attachedAnswers().contains(url.deletingPathExtension().lastPathComponent) else {reload();return}
                        picked=try inbox.keepRecording(url)
                        if voice.location==url {voice.clear()}
                        reload()
                    } catch {message="Couldn’t keep this recording. The original stays here."}
                }
                Button("Discard clip",role:.destructive) {discard=url}
            }
        }
        if unavailable>0 {
            Section {
                LabeledContent("Unavailable local files",value:unavailable.formatted(.number.locale(desk.book.region.locale)))
                    .accessibilityIdentifier("capture.unavailable")
                Button("Retry reading files"){reload()}.accessibilityIdentifier("capture.reload")
            } footer:{Text("Some files are incomplete or locked. Unlock this device and retry. Other files are still available.")}
        }
        if !items.isEmpty {
            Section("On this device") {
                ForEach(items){item in
                    Button {picked=item} label:{
                        VStack(alignment:.leading,spacing:5) {
                            Text(item.name).lineLimit(2)
                            Text(item.size+" · "+item.capturedAt.asDate.formatted()).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }.disabled(voice.inProgress && voice.location != nil)
        }
        Section {Button("Device settings",systemImage:"gear"){desk.panel = .deviceSettings}}
            .disabled(voice.inProgress)
    }

    var body:some View {
        Form {contents}
            .task(id:inbox.folder){picked=nil;reviewing=nil;message="";reload();showIncomingItem()}
            .onChange(of:desk.receivedShare?.id){showIncomingItem()}
            .onDrop(of:[.url,.text,.image,.pdf,.audio],isTargeted:nil) {providers in
                guard !working,!voice.inProgress,!desk.locked,providers.count==1 else {return false}
                let original=inbox
                working=true
                Task {
                    defer {working=false}
                    do {
                        let value=try await SharedInput.read(providers[0])
                        guard !desk.locked,inbox.folder==original.folder,desk.panel == .intake else {return}
                        picked=try original.keepShare(value)
                        message="";reload()
                    } catch {message="Choose one supported item or use Open a file."}
                }
                return true
            }
            .fileImporter(isPresented:$choose,allowedContentTypes:PickedSource.types) {result in
                guard case .success(let url)=result else {return}
                let original=inbox
                working=true
                Task {
                    defer {working=false}
                    do {
                        let input=try await Task.detached{try PickedSource.read(url)}.value
                        save(input,from:original,origin:"picked")
                    } catch {message="Couldn’t open this file. Check its size or download it in Files, then retry."}
                }
            }
            .onChange(of:photo) {
                guard let photo else {return}
                let original=inbox
                working=true
                Task {
                    defer {working=false;self.photo=nil}
                    do {
                        guard let bytes=try await photo.loadTransferable(type:Data.self),
                              let image=UIImage(data:bytes),let data=image.jpegData(compressionQuality:0.87) else {throw PickedSource.Problem.unreadable}
                        save(PickedSource(name:"Photo.jpg",bytes:data),from:original,origin:"picked")
                    } catch {message="Couldn’t open the selected photo. Try another or type a note."}
                }
            }
            .fullScreenCover(isPresented:$scanner) {
                let original=inbox
                PageScanner{result in
                    scanner=false
                    switch result {
                    case .success(let input):save(input,from:original,origin:"camera")
                    case .failure:message="Scan unavailable. Try fewer pages or choose an image."
                    case nil:break
                    }
                }.ignoresSafeArea()
            }
            .sheet(item:$picked,onDismiss:finishReview){item in
                NavigationStack {
                    LocalOriginal(desk:desk,item:item,inbox:inbox)
                        .onAppear{reviewing=item}
                        .toolbar {ToolbarItem(placement:.cancellationAction){Button("Done"){picked=nil}}}
                }.tint(.pine).overlay {if phase != .active {PrivacyCover()}}
            }
            .confirmationDialog("Discard this recording from this device?",isPresented:Binding(get:{discard != nil},set:{if !$0 {discard=nil}}),presenting:discard){url in
                Button("Discard recording",role:.destructive) {
                    guard inbox.owns(url),
                          (try? desk.attachedAnswers().contains(url.deletingPathExtension().lastPathComponent))==false else {
                        reload();return
                    }
                    if voice.location==url {voice.stop()}
                    do {
                        try FileManager.default.removeItem(at:url)
                        if voice.location==url {voice.clear()}
                    } catch {message="Couldn’t remove this clip. Check device storage."}
                    reload()
                }
            }
            .onChange(of:phase) {
                if phase != .active {voice.interrupt("Recording stopped when Carry closed")}
                else {reload()}
            }
            .onChange(of:voice.recording){if !voice.recording && !voice.paused {reload()}}
            .onDisappear {voice.stop()}
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){event in
                guard let code=event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue:code) == .began else {return}
                voice.interrupt("Audio interrupted");reload()
            }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)){event in
                guard let code=event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let why=AVAudioSession.RouteChangeReason(rawValue:code),
                      [.oldDeviceUnavailable,.newDeviceAvailable,.noSuitableRouteForCategory].contains(why) else {return}
                voice.interrupt("Audio device changed");reload()
            }
    }

    private func finishReview() {
        if let reviewing,!desk.locked {
            do {try inbox.reviewed(reviewing)}
            catch {message="Couldn’t mark this item as reviewed. The original is still on this device."}
        }
        reviewing=nil
        reload()
    }
    private func showIncomingItem() {
        guard !desk.locked,let incoming=desk.receivedShare else {return}
        reload()
        guard !voice.inProgress,picked==nil,items.contains(incoming) else {return}
        picked=incoming
        desk.receivedShare=nil
    }
    private func scan() async {
        let original=inbox
        guard VNDocumentCameraViewController.isSupported else {message="Scanning is unavailable here. Choose a photo, file or text instead.";return}
        guard await AVCaptureDevice.requestAccess(for:.video) else {message="Camera access is off. Choose a photo, use Files or type a note.";return}
        guard !desk.locked,desk.panel == .intake,inbox.folder==original.folder else {return}
        scanner=true
    }
    private func save(_ input:PickedSource,from original:DeviceInbox,origin:String) {
        guard !desk.locked,desk.panel == .intake,original.folder==inbox.folder else {return}
        do {picked=try original.keep(input,origin:origin);message="";reload()}
        catch {message=(error as? PickedSource.Problem)?.localizedDescription ?? "Can’t save the file here. Check available space."}
    }
    private func reload() {
        items=[];unfinished=[];unavailable=0
        guard !desk.locked else {return}
        do {
            let result=try inbox.inventory()
            items=result.items
            unavailable=result.unavailable
            let linked=try desk.attachedAnswers()
            unfinished=try inbox.recordings().filter { url in
                !linked.contains(url.deletingPathExtension().lastPathComponent) &&
                    (url != voice.location || !(voice.recording || voice.paused))
            }
        } catch {message="Can’t read files right now. Unlock this device and try again."}
    }
}

struct ListenToClip:View {
    var url:URL?
    var bytes:Data?
    @State private var audio:AVAudioPlayer?
    @State private var unavailable=false
    @State private var playing=false
    @Environment(\.scenePhase) var phase
    var body:some View {
        Group {
            if let audio {
                TimelineView(.periodic(from:.now,by:0.5)){context in
                    HStack {
                        Button(audio.isPlaying ? "Pause playback":"Play",systemImage:audio.isPlaying ? "pause.fill":"play.fill"){
                            if audio.isPlaying {audio.pause()}
                            else {
                                if audio.currentTime>=audio.duration {audio.currentTime=0}
                                playing=audio.play()
                            }
                            playing=audio.isPlaying
                        }.buttonStyle(.borderless)
                        Spacer()
                        Text(time(audio.currentTime)+" / "+time(audio.duration)).monospacedDigit().font(.footnote)
                    }.id(playing)
                }
            } else if unavailable {Text("The clip couldn’t be played. The original remains on this device.")}
            else {ProgressView()}
        }.task {
            do {
                if let url {audio=try AVAudioPlayer(contentsOf:url)}
                else if let bytes {audio=try AVAudioPlayer(data:bytes)}
            } catch {unavailable=true}
        }.onDisappear{audio?.stop()}
            .onChange(of:phase){if phase != .active {audio?.pause()}}
    }
    private func time(_ value:TimeInterval)->String {String(format:"%d:%02d",Int(value)/60,Int(value)%60)}
}

// The destination and send action should stay reachable even for a file
// with thousands of short lines. This excerpt never replaces the source.
struct IntakeExcerpt {
    let first:String
    let more:String
    let partial:Bool
    init(_ text:String) {
        let prefix=text.prefix(4000)
        more=String(prefix)
        partial=prefix.endIndex != text.endIndex
        var lines=0
        first=String(prefix.prefix(240).prefix { ch in
            if ch.isNewline {lines+=1}
            return lines<6
        })
    }
}

private struct IntakeTextPreview:View {
    let excerpt:IntakeExcerpt
    @State private var expanded=false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if excerpt.partial {
                Label("Only the beginning is shown. Sending includes the whole file.",systemImage:"doc.text")
                    .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("capture.previewHint")
            }
            if excerpt.first != excerpt.more {
                Button {
                    expanded.toggle()
                } label:{
                    if expanded {Label("Collapse preview",systemImage:"chevron.up")}
                    else {Label("Expand preview",systemImage:"chevron.down")}
                }.buttonStyle(.borderless).accessibilityIdentifier("capture.expand")
            }
            Text(verbatim:expanded ? excerpt.more:excerpt.first).textSelection(.enabled)
                .privacySensitive().accessibilityIdentifier("capture.excerpt")
        }
    }
}

private struct LocalOriginal:View {
    @Bindable var desk:Desk
    let item:DeviceInbox.Item
    let inbox:DeviceInbox
    @State private var bytes:Data?
    @State private var space=""
    @State private var attachmentTask=""
    @State private var text=""
    @State private var problem=""
    @State private var confirm=false
    @State private var export=false
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        Form {
            if !problem.isEmpty {Text(problem).foregroundStyle(.secondary)}
            Section("On this device") {
                Text(item.name).font(.headline)
                Text(item.size+" · "+item.capturedAt.asDate.formatted()).font(.footnote)
                if let data=bytes {
                    if item.ext=="pdf" {
                        ReadingPDF(bytes:data).frame(height:390)
                        if let scope=desk.book.studyScope {
                            Button("Study this PDF",systemImage:"rectangle.split.2x1"){
                                dismiss()
                                desk.showSource(StudySource(item,space:scope))
                            }
                        }
                    }
                    else if let image=UIImage(data:data) {Image(uiImage:image).resizable().scaledToFit()}
                    else if ["txt","md","markdown","csv"].contains(item.ext),let value=String(data:data,encoding:.utf8) {
                        IntakeTextPreview(excerpt:IntakeExcerpt(value)).id(item.id)
                        if value.utf16.count<=100_000 {
                            Button("Open in a new note") {
                                guard desk.inboxFiles.folder==inbox.folder,!desk.locked,desk.stored else {return}
                                desk.new(in:desk.space)
                                desk.edit(title:String((item.name as NSString).deletingPathExtension.prefix(120)),text:value)
                                dismiss();desk.panel=nil
                            }
                        }
                    } else {ListenToClip(bytes:data)}
                    Button("Save a copy to Files"){export=true}
                        .fileExporter(isPresented:$export,document:SavedOriginal(data:data),contentType:.data,defaultFilename:item.name) {
                            if case .failure=$0 {problem="Choose another location to save a copy."}
                        }
                }
            }
            if let account=desk.account,account.owner==inbox.owner,bytes != nil {
                Section {
                    LabeledContent("Account",value:account.name)
                    Picker("Destination",selection:$space) {
                        Text("Private inbox").tag("")
                        ForEach(account.spaces){s in Text(s.display(in:account.spaces)).tag(s.id)}
                    }
                    .onChange(of:space){attachmentTask=""}
                    CaptureTaskPicker(account:account,space:space,task:$attachmentTask)
                    TextField("Add a note",text:$text,axis:.vertical)
                    Button("Send to workspace") {deliver(account)}
                        .disabled(!desk.stored || text.utf16.count>100000 || desk.busy)
                } footer:{Text("After you send, the original moves to your saved or pending captures. You can retry a pending upload after reconnecting.")}
            }
            Button("Remove from this device",role:.destructive){confirm=true}
                .confirmationDialog("Remove this local file?",isPresented:$confirm,titleVisibility:.visible){
                    Button("Remove",role:.destructive){
                        do {try inbox.discard(item);dismiss()} catch {problem="Couldn’t remove this local file."}
                    }
                }
        }.navigationTitle("Review file")
            .task(id:item.id){
                guard !desk.locked,desk.inboxFiles.folder==inbox.folder else {return}
                do {bytes=try inbox.read(item)} catch {problem="This copy couldn’t be read. The original stays here."}
            }
    }
    private func deliver(_ account:Account) {
        guard desk.inboxFiles.folder==inbox.folder,desk.account?.device==account.device,!desk.locked else {return}
        do {
            if !desk.book.clips.contains(where:{$0.id==item.id}) && account.library?.captures?.contains(where:{$0.id==item.id}) != true {
                let queued=try inbox.queued(item,account:account,space:space.isEmpty ? nil:space,text:text,task:attachmentTask.isEmpty ? nil:attachmentTask)
                guard desk.queueClip(queued) else {problem="Can’t save this upload yet. Keep the file here.";return}
                Task {await desk.sendClip(queued)}
            }
            try inbox.discard(item)
            dismiss()
            desk.panel = .clips
        }catch {problem="Check storage and the selected project. Your original is still here."}
    }
}
