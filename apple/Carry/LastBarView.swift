import SwiftUI
import AVFAudio
import PDFKit

private func byteLabel(_ n:Int)->String {"\(n.formatted()) bytes"}

struct LastBarView:View {
    @Bindable var desk:Desk
    @State private var create=false
    @State private var startingNote:String?
    @State private var updating:String?
    private var saved:[StudyPack] {desk.book.offlinePacks.filter{$0.state != .removed && desk.book.note($0.note)?.space==$0.space}}
    var body:some View {
        Group {
            if desk.files.window != nil {
                ContentUnavailableView("Use the main window",systemImage:"rectangle.on.rectangle",
                    description:Text("Offline study material belongs to the main window on this device."))
            } else if let id=desk.packSelection,let value=desk.book.pack(id),value.state != .removed {
                PackDetail(desk:desk,pack:value,replace:{
                    startingNote=value.note;updating=value.id;create=true
                }).id(id)
            } else if let account=desk.account {
                List {
                    if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
                    Section {
                        Label("Study without a connection",systemImage:"arrow.down.circle")
                            .font(.system(.title2,design:.serif).weight(.medium)).foregroundStyle(Color.pine)
                        Text("Choose a note, the readings you’ll need and a data limit. Check the copy on this "+desk.label+" before leaving.")
                        Button("Prepare a study pack"){startingNote=desk.book.selected;updating=nil;create=true}
                            .disabled(account.notes.isEmpty || desk.transferring != nil)
                        if account.notes.isEmpty {Text("Save a note to your workspace to get started.")}
                    }
                    if !saved.isEmpty {
                        Section("On this "+desk.label) {
                            ForEach(saved){pack in
                                Button {desk.packSelection=pack.id} label:{
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(pack.options.goal).font(.headline).foregroundStyle(.primary)
                                        Text(desk.packState(pack).title+" · \(pack.options.minutes) min · \(pack.entries.count) readings")
                                            .foregroundStyle(.secondary).font(.callout)
                                    }
                                }
                            }
                        }
                    }
                    let nearby=(account.library?.packs ?? []).filter{$0.device != account.device}
                    if !nearby.isEmpty {
                        Section {
                            ForEach(nearby,id:\.pack){report in
                                if let note=desk.book.note(report.note),note.space==report.space,
                                   let other=account.devices.first(where:{$0.id==report.device}) {
                                    Text(note.title.noteTitle).font(.headline)
                                    Text(other.label+" reported "+(report.state == .ready ? "a verified copy":report.state.title.lowercased())+" · "+report.at.asDate.formatted())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } header:{Text("Other devices")} footer:{Text("Each device must check its own copy.")}
                    }
                    Section("Needs a connection"){
                        Text("Current source checks, remote work, cloud transcription and sending changes to another device.")
                        Button("Refresh workspace"){Task {await desk.refresh();await desk.checkPacks()}}
                            .disabled(desk.busy || desk.transferring != nil)
                    }
                }
            }
        }
        .sheet(isPresented:$create){PackComposer(desk:desk,selected:startingNote,updating:updating)}
    }
}

struct PackComposer:View {
    @Bindable var desk:Desk
    @Environment(\.dismiss) private var dismiss
    @State private var selected:String
    @State private var options:PackOptions
    @State private var available:[String:Int]=[:]
    @State private var checking=true
    @State private var free=0
    @State private var detail=false
    let prior:String?
    init(desk:Desk,selected:String?,updating:String?=nil){
        self.desk=desk
        let note=desk.book.note(selected) ?? desk.account?.notes.first
        _selected=State(initialValue:note?.id ?? "")
        if let updating,let old=desk.book.pack(updating),old.note==note?.id,old.space==note?.space,
           old.device==desk.account?.device,old.hasAccess(desk.book) {
            prior=updating
            var copy=old.options
            if copy.departure<Date() {copy.departure=Date().addingTimeInterval(3600)}
            _options=State(initialValue:copy)
        } else {
            prior=nil
            _options=State(initialValue:PackOptions(goal:"Review "+(note?.title.noteTitle ?? "my note")))
        }
    }
    private var notes:[Note] {desk.account?.notes ?? []}
    private var readings:[FileInfo] {(desk.account?.library?.files ?? []).filter{$0.space==desk.book.note(selected)?.space}}
    private var exercises:[ShortItem] {desk.book.spare.items.filter{$0.note==selected && $0.format.practice && $0.visible(in:desk.book)}}
    private var linkID:String {selected+(desk.account?.cursor ?? "")}
    var body:some View {
        NavigationStack {
            Form {
                Section("What can I finish?") {
                    if prior != nil {
                        Text("The earlier pack stays available. This update has its own transfer limit.").font(.footnote)
                    }
                    Picker("Working note",selection:Binding(get:{selected},set:{id in
                        guard id != selected else {return}
                        selected=id
                        options.goal="Review "+(desk.book.note(id)?.title.noteTitle ?? "my note")
                        options.task=nil;options.include=[];options.extra=[];options.exercise=nil;options.lecture=nil;options.practice=nil
                    })) {
                        ForEach(notes){n in Text(n.title.noteTitle+" · "+(desk.account?.spaces.first{$0.id==n.space}?.title ?? "")).tag(n.id)}
                    }
                    if let note=desk.book.note(selected) {
                        let tasks=(desk.account?.spaces.first{$0.id==note.space}?.details.tasks ?? []).filter{!$0.done && $0.note==selected}
                        if !tasks.isEmpty {
                            Picker("Task",selection:$options.task) {
                                Text("Study this note").tag(nil as String?)
                                ForEach(tasks){task in Text(task.title).tag(Optional(task.id))}
                            }.onChange(of:options.task){_,next in
                                if let task=tasks.first(where:{$0.id==next}) {options.goal=task.title}
                            }
                        }
                    }
                    TextField("Study goal",text:$options.goal,axis:.vertical)
                    Stepper("\(options.minutes) minutes",value:$options.minutes,in:5...180,step:5)
                    DatePicker("Departure",selection:$options.departure,in:Date()...)
                    learning
                    if !exercises.isEmpty {
                        Picker("Exercise",selection:$options.exercise) {
                            Text("No exercise").tag(nil as String?)
                            ForEach(exercises){item in Text(item.prompt).tag(Optional(item.id))}
                        }
                    } else {Text("Prepare an exercise in Spare Five to include it.").font(.footnote).foregroundStyle(.secondary)}
                }
                Section {
                    Stepper("\(options.allowance / 1_000_000) MB remaining",value:$options.allowance,in:1_000_000...250_000_000,step:1_000_000)
                    Toggle("Wi-Fi only",isOn:$options.wifiOnly)
                    if options.wifiOnly && !TransferPath.shared.wifi {Text("Waiting for unmetered Wi-Fi.")}
                } header:{Text("On this "+desk.label)} footer:{Text("The estimate includes file encoding and an allowance for each request. Carrier charges and system traffic can differ.")}
                if let note=desk.book.note(selected) {
                    let proposal=PackProposal(note,options:options,book:desk.book,available:available)
                    dependencies(proposal)
                    costs(proposal)
                    if !checking && (!proposal.fits || proposal.freeNeeded>free) {
                        alternative(proposal)
                    }
                    Section {
                        Button("Prepare on this "+desk.label){
                            dismiss()
                            Task {await desk.preparePack(proposal)}
                        }.disabled(!proposal.fits || proposal.freeNeeded>free || checking || desk.transferring != nil)
                    } footer:{
                        Text("This device checks every file and shares only the pack status, time and workspace references. Existing packs and pending changes stay in place.")
                    }
                }
            }
            .task(id:linkID){await check()}
            .navigationTitle("Prepare for offline study").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
        }
    }
    @ViewBuilder private var learning:some View {
        let questions=desk.book.practiceCards.filter{$0.note==selected && $0.eligible(in:desk.book)}
        if !questions.isEmpty || options.practice != nil {
            Picker("Practice",selection:$options.practice) {
                Text("No question").tag(nil as String?)
                ForEach(questions){c in Text(c.name+" · "+c.format).tag(Optional(c.id))}
            }
        }
        let markers=desk.book.markers.filter{$0.note==selected && $0.current(in:desk.book)}
        if !markers.isEmpty || options.lecture != nil {
            Picker("Lost Here",selection:$options.lecture) {
                Text("No marker").tag(nil as String?)
                ForEach(markers){m in Text(m.value.timestamp+" · "+m.value.title).tag(Optional(m.id))}
            }
        }
    }
    @ViewBuilder private func dependencies(_ proposal:PackProposal)->some View {
        Section("What you’ll use"){
            Label(proposal.note.title.noteTitle+" · revision \(proposal.note.revision)",systemImage:"note.text")
            Text("Saved note, pages and any drafts on this device.").font(.footnote)
            if let c=proposal.card {Label(c.name+" · question and answer checks",systemImage:"rectangle.stack")}
            if let m=proposal.marker {
                Label(m.value.title+" · "+m.value.timestamp,systemImage:"bookmark.circle")
                if m.value.recordedHere==true && m.value.audio==nil {Text("Device-only recording is separate from the pack.").font(.footnote)}
            }
            if let exercise=proposal.exercise {Label(exercise.prompt,systemImage:"checklist")}
            ForEach(proposal.items){item in
                VStack(alignment:.leading,spacing:4) {
                    Text(item.meta.name)
                    Text(item.reason+" · "+item.viewer+" · "+item.meta.size+" · revision "+item.meta.revision)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !readings.isEmpty {
                DisclosureGroup("Choose readings and extras",isExpanded:$detail) {
                    ForEach(readings){item in
                        let linked=proposal.items.contains{$0.meta.file==item.file && $0.required} && !options.include.contains(item.file)
                        if linked {Label(item.name,systemImage:"link")}
                        else {
                            Picker(item.name,selection:Binding(get:{
                                options.include.contains(item.file) ? 1:options.extra.contains(item.file) ? 2:0
                            },set:{i in
                                options.include.remove(item.file);options.extra.remove(item.file)
                                if i==1 {options.include.insert(item.file)}
                                if i==2 {options.extra.insert(item.file)}
                            })) {
                                Text("Leave out").tag(0);Text("Required").tag(1);Text("Extra").tag(2)
                            }
                        }
                    }
                }
            }
            ForEach(proposal.missing,id:\.self){problem in Label(problem,systemImage:"exclamationmark.triangle")}
        }
    }
    @ViewBuilder private func costs(_ p:PackProposal)->some View {
        Section("Data and storage") {
            if checking {ProgressView("Checking saved copies")}
            else {
                LabeledContent("Verified here",value:byteLabel(p.bytesHere))
                LabeledContent("Still needed",value:byteLabel(p.bytesNeeded))
                LabeledContent("Encoding and requests",value:byteLabel(p.estimate-p.bytesNeeded))
                LabeledContent("Estimated transfer",value:byteLabel(p.estimate))
                LabeledContent(p.delta>=0 ? "Within limit by":"Over limit by",value:byteLabel(abs(p.delta))).bold()
                LabeledContent("Temporary space",value:byteLabel(p.freeNeeded-p.bytesNeeded))
                LabeledContent("Free on device",value:byteLabel(free))
                if free<p.freeNeeded {Text("Free up "+byteLabel(p.freeNeeded-free)+" to prepare these readings.")}
                if !options.extra.isEmpty {Button("Remove extras"){options.extra=[]}}
            }
        }
    }
    @ViewBuilder private func alternative(_ proposal:PackProposal)->some View {
        Section("A smaller session") {
            if let smaller=proposal.smaller(in:desk.book,available:available,free:free) {
                Text(smaller.options.goal).font(.headline)
                Text(smaller.note.title.noteTitle).foregroundStyle(.secondary)
                LabeledContent("Estimated transfer",value:byteLabel(smaller.estimate))
                LabeledContent("Within limit by",value:byteLabel(smaller.delta))
                if !smaller.items.isEmpty {
                    ForEach(smaller.items){item in Label(item.meta.name,systemImage:"doc")}
                }
                Button("Review this smaller session"){
                    selected=smaller.note.id
                    options=smaller.options
                    detail=false
                }.accessibilityIdentifier("pack.alternative")
            } else {
                Button("Write questions in a new note"){
                    guard let space=desk.account?.spaces.first(where:{$0.id==proposal.note.space}) else {return}
                    dismiss();desk.panel=nil;desk.new(in:space)
                }
                Text("Writing a new note needs no download. Return to the larger goal when you have enough data.")
            }
        }
    }
    private func check() async {
        checking=true
        guard let store=desk.packFiles,(try? store.prepare()) != nil else {checking=false;return}
        let all=readings.map{PackEntry(meta:$0,reason:"",required:true)}
        let checked=await desk.packSizes(store,items:all)
        if !Task.isCancelled {available=checked;free=store.available;checking=false}
    }
}

private struct PackDetail:View {
    @Bindable var desk:Desk
    let pack:StudyPack
    let replace:()->Void
    @State private var removing=false
    private var state:PackPhase {desk.packState(pack)}
    private var changing:Bool {desk.transferring != nil || desk.reportingPacks.contains(pack.id) || desk.checkingPacks.contains(pack.id)}
    private var allowed:Bool {pack.hasAccess(desk.book) && !desk.locked}
    var body:some View {
        List {
            Button("All study packs",systemImage:"chevron.left"){desk.packSelection=nil}
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            Section {
                if allowed {Text(pack.options.goal).font(.system(.title2,design:.serif).weight(.medium))}
                Label(state.title,systemImage:state == .ready ? "checkmark.circle":"arrow.down.circle").font(.headline)
                    .foregroundStyle(state == .ready ? Color.pine:Color.primary)
                Text("\(pack.options.minutes) min · departure "+pack.options.departure.formatted())
                if let at=pack.checked {Text("Last check "+at.formatted()).font(.footnote)}
                if !allowed {Text("Sign in to this workspace and recheck access. Your edits stay on this device.")}
                else if let problem=pack.problem {Text(problem)}
                if desk.checkingPacks.contains(pack.id) {ProgressView("Checking saved copies")}
                if allowed,!pack.failedReadings.isEmpty {
                    LabeledContent("Readings to repair",value:String(pack.failedReadings.count))
                    LabeledContent("Estimated retry",value:byteLabel(pack.remainingEstimate))
                    if pack.remainingEstimate>pack.remaining {
                        LabeledContent("Over limit by",value:byteLabel(pack.remainingEstimate-pack.remaining))
                    }
                }
                if let expiry=desk.account?.offlineUntil {Text("Offline access until "+expiry.asDate.formatted()).foregroundStyle(.secondary)}
            }
            material
            actions
            usage
            Section {
                Button("Remove study pack",role:.destructive){removing=true}.disabled(changing)
            }.alert("Remove the downloaded pack?",isPresented:$removing) {
                Button("Cancel",role:.cancel){}
                Button("Remove pack",role:.destructive){Task{await desk.removePack(pack.id,extrasOnly:false)}}
            } message:{Text("This keeps your notes, drawings, answers, recordings, other packs and workspace originals.")}
        }
    }
    @ViewBuilder private var material:some View {
        if allowed {
            Section("Work here"){
                if let note=desk.book.note(pack.note) {
                    Button("Open "+note.title.noteTitle,systemImage:"note.text"){desk.openPackNote(pack)}
                }
                if let id=pack.options.practice {
                    Button("Start saved practice"){desk.showPractice(card:id)}.disabled(state != .ready)
                }
                if let id=pack.options.lecture {
                    Button("Open saved marker"){desk.showLecture(marker:id)}.disabled(state != .ready)
                }
                if pack.exercise != nil {
                    let last=desk.book.lastExercise(in:pack)
                    if let last {
                        DisclosureGroup("Last attempt on this device") {
                            Text(last.item.prompt)
                            LabeledContent("Your answer",value:last.response)
                            if let check=last.checkedAnswer {
                                Text(desk.book.region.label(check.label))
                                LabeledContent("Checked here",value:check.checked.formatted())
                            } else {Text(desk.book.region.label(last.result.label))}
                            Text("Your answer and result stay on this device.").font(.footnote)
                        }
                    }
                    if desk.book.spare.active != nil {Button("Resume Spare Five"){desk.panel = .spare}}
                    else {Button(last==nil ? "Start saved exercise":"Practice again"){desk.runExercise(pack)}.disabled(state != .ready)}
                }
                Button("Focus timer",systemImage:"timer"){desk.showFocus()}
                Button("Keep a voice answer here",systemImage:"mic"){desk.panel = .intake}
                if desk.book.draft(pack.note) != nil {Text("The note has local changes. Removing this pack keeps them.")}
            }
            if !pack.entries.isEmpty {
                Section {
                    ForEach(pack.entries){item in
                        let installed=pack.progress[item.key]
                        let here=installed?.offset ?? 0
                        NavigationLink {
                            OfflineReading(desk:desk,packID:pack.id,item:item)
                        } label:{
                            VStack(alignment:.leading,spacing:4) {
                                Text(item.meta.name)
                                Text(item.reason+" · revision "+item.meta.revision+" · "+item.viewer)
                                    .font(.footnote).foregroundStyle(.secondary)
                                if let issue=installed?.issue {
                                    Label(issue.localizedDescription,systemImage:"exclamationmark.triangle").font(.caption)
                                    if let at=installed?.checked {Text(at.formatted()).font(.caption).foregroundStyle(.secondary)}
                                } else if let opened=installed?.opened {Text("Opened "+opened.formatted()).font(.caption)}
                                else if here==item.meta.bytes {Text("Check local copy").font(.caption)}
                                else {ProgressView(value:Double(here),total:Double(max(1,item.meta.bytes)))}
                            }
                        }
                        .disabled(!item.accessible(in:desk.book,now:Date(),exact:false))
                    }
                } header:{Text("Readings")} footer:{Text("A saved copy keeps the revision used in this pack. Check online for changes.")}
            }
        }
    }
    @ViewBuilder private var actions:some View {
        Section {
            if desk.transferring==pack.id {
                ProgressView(desk.pauseRequested ? "Finishing this part":"Checking and downloading")
                Button("Pause after this part"){desk.pausePack()}
            } else {
                if pack.device != desk.account?.device,let new=desk.account?.device {
                    Button("Recheck for this sign-in"){
                        var next=pack;next.device=new;next.reported=nil;next.update(.paused)
                        if desk.persistPack(next) {Task {await desk.checkPacks(pack.id)}}
                    }.disabled(changing)
                }
                if allowed && state != .ready {Button("Resume missing items"){Task {await desk.resumePack(pack.id)}}.disabled(changing || !pack.current(desk.book))}
                Button("Check local copies"){Task {await desk.checkPacks(pack.id)}}.disabled(changing || !allowed)
                Button("Prepare an updated pack",action:replace).disabled(changing || !allowed)
                if pack.reported != pack.sequence {
                    Button("Share latest check with my devices"){Task{await desk.reportOffline(pack.id)}}.disabled(changing || !allowed)
                }
                if pack.entries.contains(where:{!$0.required}) {
                    Button("Remove extras"){Task{await desk.removePack(pack.id,extrasOnly:true)}}.disabled(changing)
                }
            }
        } footer:{Text("Workspace changes, shared status and downloaded files are tracked separately. Receipts for this pack stay on this device.")}
    }
    @ViewBuilder private var usage:some View {
        Section("Transfer") {
            LabeledContent("Files transferred",value:byteLabel(pack.downloaded))
            LabeledContent("Request and response bytes",value:byteLabel(pack.spent))
            if pack.uncertain+pack.reserved>0 {LabeledContent("Reserved",value:byteLabel(pack.uncertain+pack.reserved))}
            LabeledContent("Left in allowance",value:byteLabel(pack.remaining))
            Button("Add 1 MB to allowance"){
                var value=pack;value.options.allowance+=1_000_000
                desk.persistPack(value)
            }.disabled(changing || pack.options.allowance>999_000_000)
            Toggle("Wi-Fi only",isOn:Binding(get:{pack.options.wifiOnly},set:{on in
                var value=pack;value.options.wifiOnly=on;desk.persistPack(value)
            })).disabled(changing)
        }
    }

}

private struct OfflineReading:View {
    @Bindable var desk:Desk
    let packID:String
    let item:PackEntry
    @State private var data:Data?
    @State private var player:AVAudioPlayer?
    @State private var error:String?
    private var allowed:Bool {
        guard let pack=desk.book.pack(packID),pack.hasAccess(desk.book),pack.entries.contains(item),pack.state != .removed else {return false}
        return item.accessible(in:desk.book,now:Date(),exact:false)
    }
    var body:some View {
        Group {
            if !allowed {ContentUnavailableView("Reconnect to check access",systemImage:"lock")}
            else if let error {ContentUnavailableView("Check the reading",systemImage:"exclamationmark.triangle",description:Text(error))}
            else if let data {
                if item.meta.kind=="pdf" {
                    VStack(spacing:12) {
                        if item.meta.provider=="local",let pack=desk.book.pack(packID) {
                            Button("Annotate beside my note",systemImage:"pencil.tip"){
                                desk.select(pack.note);desk.showSource(StudySource(item.meta))
                            }
                        }
                        PackPDF(data:data)
                    }
                } else if item.meta.kind=="photo",let image=UIImage(data:data) {
                    Image(uiImage:image).resizable().scaledToFit()
                } else if item.meta.kind=="audio" {
                    HStack {
                        Button("Play",systemImage:"play.fill"){
                            if player==nil {player=try? AVAudioPlayer(data:data)}
                            if player?.play() != true {error="The audio player could not start."}
                        }
                        Button("Pause",systemImage:"pause.fill"){player?.pause()}
                    }.buttonStyle(.bordered)
                } else {
                    ScrollView([.vertical,.horizontal]){Text(PackFiles.text(data) ?? "").textSelection(.enabled).font(.body.monospaced()).padding()}
                }
            } else {ProgressView("Opening saved copy")}
        }
        .navigationTitle(allowed ? item.meta.name:"Reading")
        .task(id:allowed) {
            if !allowed {player?.stop();data=nil;return}
            guard let files=desk.packFiles else {return}
            let entry=item
            do {
                let result=try await Task.detached(priority:.userInitiated){
                    let bytes=try files.read(entry)
                    try PackFiles.decode(bytes,as:entry.meta)
                    return bytes
                }.value
                if allowed,!Task.isCancelled {data=result}
            } catch {
                self.error=(error as? PackIssue ?? .unsupported).localizedDescription
                await desk.checkPacks(packID)
            }
        }.onDisappear{player?.stop();player=nil}
    }
}
private struct PackPDF:UIViewRepresentable {
    let data:Data
    func makeUIView(context:Context)->PDFView {
        let view=PDFView()
        view.document=PDFDocument(data:data)
        view.autoScales=true
        return view
    }
    func updateUIView(_ uiView:PDFView,context:Context){}
}
