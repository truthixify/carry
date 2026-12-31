import SwiftUI
import AVFAudio

struct VoiceView:View {
    @Bindable var desk:Desk
    @State private var engine=AnswerAudio()
    @Environment(\.scenePhase) private var phase
    @State private var composing=false
    @State private var recovered:[URL]=[]
    @State private var language:String
    init(desk:Desk) {
        self.desk=desk
        _language=State(initialValue:desk.book.region.transcription ?? "en")
    }
    @State private var remove:URL?
    @State private var unavailableAnswer:VoiceDraft?
    private func includes(space:String,note:String)->Bool {
        (desk.voiceSpace==nil || desk.voiceSpace==space) && (desk.voiceNote==nil || desk.voiceNote==note)
    }
    private var available:[VoiceDraft] {
        desk.book.voiceDrafts.filter{includes(space:$0.item.space,note:$0.item.note) && $0.item.visible(in:desk.book)}
    }
    private var sessions:[VoiceDraft] {
        available.filter{$0.words.isEmpty && $0.allowsCapture(in:desk.book,retake:false)}
    }
    private var shared:[VoiceIndex] {desk.voiceIndex.filter{includes(space:$0.space,note:$0.note) && desk.book.voice($0.id)==nil}}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if !engine.notice.isEmpty {Text(engine.notice).font(.callout)}
            if let id=desk.voiceSelection {
                Button("All voice answers",systemImage:"chevron.left"){
                    engine.stop();desk.voiceSelection=nil
                }
                if let draft=desk.book.voice(id),draft.item.visible(in:desk.book) {
                    VoiceEditor(desk:desk,draft:draft,engine:engine,language:$language).id(id)
                } else if let info=desk.voiceIndex.first(where:{$0.id==id}) {
                    VoiceCloud(desk:desk,id:id,space:info.space,language:language,engine:engine,remote:.constant(nil)).id(id)
                } else {Text("This answer is no longer available.")}
            } else {
                if engine.deadline != nil {live}
                else {index}
            }
        }
        .onAppear {reload()}
        .onChange(of:desk.voiceSelection){_,next in if next==nil {reload()}}
        .onChange(of:phase){_,next in if next != .active {engine.interrupt("Carry left the foreground.")}}
        .onChange(of:desk.session){_,_ in engine.stop();remove=nil;unavailableAnswer=nil;recovered=[]}
        .onChange(of:desk.locked){_,locked in if locked {engine.stop()}}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){_ in engine.interrupt("Audio was interrupted.")}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)){n in
            guard let code=n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let kind=AVAudioSession.RouteChangeReason(rawValue:code),
                  [.newDeviceAvailable,.oldDeviceUnavailable,.noSuitableRouteForCategory,.override].contains(kind) else {return}
            engine.interrupt("Audio output changed.")
        }
        .onDisappear {engine.stop()}
        .sheet(isPresented:$composing){VoiceComposer(desk:desk)}
        .confirmationDialog("Delete local answer?",isPresented:Binding(get:{unavailableAnswer != nil},set:{if !$0 {unavailableAnswer=nil}}),presenting:unavailableAnswer){draft in
            Button("Delete local answer",role:.destructive){desk.deleteVoiceHere(draft)}
        } message:{_ in Text("This removes the local answer and its recordings. Shared copies and review history stay in place.")}
        .confirmationDialog("Delete this recovered recording?",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}}),presenting:remove){url in
            Button("Delete recording",role:.destructive) {
                guard desk.voiceInbox.owns(url) else {return}
                engine.stop()
                do {try desk.removeRecoveredVoice(url);reload()}
                catch {desk.message="Couldn’t remove this recording. Try again."}
            }
        }
    }
    private func reload() {
        recovered=(try? desk.recoveredVoiceClips()) ?? []
    }
    private var live:some View {
        Section("Hands-free · local clips") {
            if let end=engine.deadline {Text(timerInterval:Date()...max(Date().addingTimeInterval(0.1),end),countsDown:true).monospacedDigit()}
            if let draft=desk.book.voice(engine.activeID) {Text(draft.item.prompt).font(.title3)}
            Label(engine.phase,systemImage:engine.mic.recording ? "mic.fill":"waveform")
            Button("Stop now",role:.destructive){engine.stop("Session ended. Check your saved clips.")}
                .buttonStyle(.borderedProminent)
            Text("Say “Stop” at a pause or tap Stop now. Review and correct each turn before sharing it.").font(.footnote)
        }
    }
    @ViewBuilder private var index:some View {
        Section {
            Button("New voice answer",systemImage:"waveform.badge.plus"){engine.stop();composing=true}
            if desk.voiceNote != nil,let note=desk.book.note(desk.voiceNote) {Text(note.title.noteTitle).foregroundStyle(.secondary)}
            if desk.voiceSpace != nil || desk.voiceNote != nil {
                Button("Show all voice answers") {engine.stop();desk.showVoice()}
            }
            if sessions.count>=2 {HandsFreeStart(desk:desk,engine:engine,items:sessions,language:$language)}
        } footer:{
            Text(sessions.count<2 ? "Choose a saved paragraph. Type or record here. Prepare two unanswered questions in one project to go hands-free.":"Recording and speech recognition stay on this device unless you choose connected speech.")
        }
        if !available.isEmpty {
            Section("On this device") {
                ForEach(available){v in
                    Button {
                        engine.stop();desk.voiceSelection=v.id
                    } label:{
                        VStack(alignment:.leading,spacing:4) {
                            Text(v.item.prompt).lineLimit(2)
                            Text(v.item.title.noteTitle+" · "+(v.turn.decision != nil ? "In Review":v.pending != nil ? "Check delivery":v.turn.recording != nil ? "Recorded":"Draft"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if !shared.isEmpty {
            Section("In this workspace") {
                ForEach(shared){turn in
                    Button((desk.book.note(turn.note)?.title.noteTitle ?? "Answer")+" · "+turn.status) {
                        engine.stop();desk.voiceSelection=turn.id
                    }
                }
            }
        }
        if desk.voiceSpace==nil && desk.voiceNote==nil && !recovered.isEmpty {
            Section("Recovered clips") {
                ForEach(recovered,id:\.self){url in
                    ListenToClip(url:url)
                    Button("Delete recording",role:.destructive){remove=url}
                }
            }
        }
        let unavailable=desk.book.voiceDrafts.filter{!$0.item.visible(in:desk.book)}
        if !unavailable.isEmpty {
            Section("Unavailable destinations") {
                ForEach(unavailable){v in
                    Text(v.created,style:.date)
                    Button("Remove local copy",role:.destructive){unavailableAnswer=v}.disabled(v.pending != nil)
                }
            }
        }
    }
}

private struct VoiceComposer:View {
    @Bindable var desk:Desk
    @Environment(\.dismiss) private var dismiss
    @State private var noteID=""
    @State private var key=""
    @State private var prompt=""
    @State private var problem=""
    private var notes:[Note] {
        (desk.account?.notes ?? []).filter{n in
            (desk.voiceSpace==nil || desk.voiceSpace==n.space) && (desk.voiceNote==nil || desk.voiceNote==n.id) &&
            desk.book.draft(n.id)==nil && n.blocks.contains{$0.kind=="text" && !$0.bodyText.isEmpty} &&
            desk.account?.spaces.contains(where:{$0.id==n.space})==true
        }.sorted{($0.space==desk.voiceSpace ? 0:1,$0.title)<($1.space==desk.voiceSpace ? 0:1,$1.title)}
    }
    var body:some View {
        NavigationStack {
            Form {
                if let account=desk.account,let n=notes.first(where:{$0.id==noteID}) ?? notes.first(where:{$0.id==desk.voiceNote}) ?? notes.first {
                    let blocks=n.blocks.filter{$0.kind=="text" && !$0.bodyText.isEmpty}
                    let b=blocks.first(where:{$0.key==key}) ?? blocks[0]
                    Section("Destination") {
                        Picker("Note",selection:Binding(get:{n.id},set:{noteID=$0;key=""})) {
                            ForEach(notes){v in
                                Text((account.spaces.first(where:{$0.id==v.space})?.title ?? "")+" · "+v.title.noteTitle).tag(v.id)
                            }
                        }
                        Picker("Paragraph",selection:Binding(get:{b.key},set:{key=$0})) {
                            ForEach(blocks,id:\.key){v in Text(String(v.bodyText.prefix(68))).tag(v.key)}
                        }
                        Text(b.bodyText).font(.system(.body,design:.serif))
                    }
                    Section("Question") {
                        TextField("What does this passage mean?",text:$prompt,axis:.vertical).lineLimit(2...6)
                        if prompt.utf16.count>1000 {Text("Keep your question under 1,001 characters.")}
                        if !problem.isEmpty {Text(problem)}
                        Button("Prepare answer") {
                            let question=prompt.trimmingCharacters(in:.whitespacesAndNewlines)
                            guard let item=ShortItem(account:account,note:n,block:b.key,format:.explanation,
                                    prompt:question.isEmpty ? "What does this passage mean?":question,seconds:60),
                                    desk.startVoice(item) else {problem="Check this note and its sources before answering.";return}
                            dismiss()
                        }.disabled(prompt.utf16.count>1000)
                    }
                } else {Text("Save a note with a text paragraph before preparing an answer.")}
            }
            .navigationTitle("New answer").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
        }
    }
}

struct VoiceLanguage:View {
    @Binding var language:String
    static let names=["en":"English","fr":"French","de":"German","es":"Spanish","it":"Italian","pt":"Portuguese","nl":"Dutch","multi":"Mixed · device default here"]
    var body:some View {
        Picker("Language",selection:$language) {
            Text("System default").tag("system")
            ForEach(Self.names.keys.sorted(),id:\.self){k in Text(LocalizedStringKey(Self.names[k] ?? k)).tag(k)}
        }
    }
}
private struct HandsFreeStart:View {
    @Bindable var desk:Desk
    let engine:AnswerAudio
    let items:[VoiceDraft]
    @Binding var language:String
    @State private var space=""
    @State private var duration=2
    @State private var consent=false
    private var projects:[Space] {(desk.account?.spaces ?? []).filter{s in items.filter{$0.item.space==s.id}.count>=2}}
    var body:some View {
        if let project=projects.first(where:{$0.id==space}) ?? projects.first {
            let selected=Array(items.reversed().filter{$0.item.space==project.id}.prefix(12))
            DisclosureGroup("Hands-free practice") {
                Picker("Project",selection:Binding(get:{project.id},set:{space=$0;consent=false})) {
                    ForEach(projects){p in Text(p.title).tag(p.id)}
                }
                ForEach(selected){v in Text(v.item.prompt).font(.callout)}
                VoiceLanguage(language:$language)
                Picker("Session",selection:$duration){Text("2 min").tag(2);Text("5 min").tag(5)}.pickerStyle(.segmented)
                Text("Carry reads each question aloud, records up to 30 seconds until you pause, then reads your words back. Each clip is saved here. Nothing is uploaded.").font(.footnote)
                Toggle("I have permission to record and play aloud",isOn:$consent)
                Button("Start hands-free"){engine.handsFree(desk,ids:selected.map(\.id),minutes:duration,language:language);consent=false}
                    .disabled(!consent)
            }
        }
    }
}
