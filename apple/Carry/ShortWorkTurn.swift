import SwiftUI
import AVFAudio

extension DeviceInbox {
    func shortRecording(_ key:String?)->URL? {
        guard let key,UUID(uuidString:key) != nil else {return nil}
        let url=folder.appending(path:key+".m4a")
        guard owns(url),let properties=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
              properties.isRegularFile==true,properties.isSymbolicLink != true else {return nil}
        return url
    }
}

struct ShortWorkTurn:View {
    @Bindable var desk:Desk
    let run:ShortSession
    let index:Int
    @State private var capture=VoiceCapture()
    @State private var speech=DeviceSpeech()
    @State private var includeRecording=false
    @State private var submit=false
    @State private var finish=false
    @State private var showSource=false
    @State private var transcript:String?
    @Environment(\.scenePhase) private var phase
    private var turn:ShortTurn {run.turns[index]}
    private var item:ShortItem {turn.item}
    private var recording:URL? {desk.shortInbox.shortRecording(turn.recording)}
    private var recordingActive:Bool {capture.waiting || capture.recording || capture.paused}
    private var current:Bool {
        guard !desk.locked,desk.session?.expired != true,let active=desk.book.spare.active,
              active.id==run.id,let i=active.current else {return false}
        return active.turns[i].id==item.id
    }
    private func stopCapture(_ message:String) {
        if capture.waiting {capture.stop()}
        else {capture.interrupt(message)}
    }
    private var canAnswer:Bool {current && turn.response.utf16.count<=6000 && turn.rewrite.utf16.count<=100_000 &&
        (!turn.response.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (includeRecording && recording != nil))}
    private func field(_ key:WritableKeyPath<ShortTurn,String>)->Binding<String> {
        Binding(get:{turn[keyPath:key]},set:{value in desk.editShortWork(item.id,session:run.id){$0[keyPath:key]=value}})
    }
    private func update(_ edit:(inout ShortSession)->Void) {
        guard current else {return}
        desk.changeBook{edit(&$0.spare.runs[0])}
    }
    private func end(_ result:ShortTurn.Result) {
        guard current else {return}
        desk.changeBook {book in
            book.spare.runs[0].complete(result)
            if result == .kept {book.spare.items.removeAll{$0.id==item.id}}
        }
    }
    var body:some View {
        Section {
            HStack {
                Text("\(index+1) of \(run.turns.count)")
                Spacer()
                ShortTimeMenu(run:run){seconds in
                    guard current,!recordingActive,!speech.working else {return}
                    desk.changeBook {try $0.spare.runs[0].shorten(to:seconds)}
                }.disabled(recordingActive || speech.working)
                Button(run.paused ? "Resume":"Pause") {
                    if run.paused {update{$0.since=Date()}}
                    else {stopCapture("Paused");speech.cancel();includeRecording=false;update{$0.pause()}}
                }.buttonStyle(.borderless)
            }
            TimelineView(.periodic(from:.now,by:1)){clock in
                let left=run.remaining(clock.date)
                if left==0 {Text("Time is up. Keep your answer or stop here.")}
                else if !turn.attempted && left<max(15,item.seconds-turn.seconds) {
                    Text("This may take longer than you have. Try another item or save it for later.")
                }
            }
            if !run.paused {
                Picker("Input",selection:Binding(get:{run.request.input},set:{mode in
                    if mode == .type {stopCapture("Switched to typing");includeRecording=false}
                    update{$0.request.input=mode}
                })){
                    ForEach(ShortInput.allCases,id:\.self){v in Text(desk.book.region.label(v.label)).tag(v)}
                }
            }
        }
        if run.paused {Text("Paused. Your draft stays on this device.")}
        else if item.visible(in:desk.book) {
            Section {
                Text(item.prompt).font(.title3.weight(.medium))
                Text(desk.book.region.label(item.format.finish)).foregroundStyle(.secondary)
                if let warning=item.problem(in:desk.book,offline:desk.offline || run.request.offline) {
                    Label(desk.book.region.label(warning),systemImage:"exclamationmark.circle").foregroundStyle(.orange)
                }
                if run.request.input == .voice && item.format != .explanation {
                    Text("This item needs a choice or typing. Switch input or choose another task.")
                }
                if !item.format.practice || turn.revealed || showSource {
                    Text(item.source).font(.system(.body,design:.serif)).lineLimit(showSource ? nil:5).textSelection(.enabled)
                    if let reference=item.reference {Text(reference).font(.callout)}
                }
                Button(showSource ? "Less context":"Read original passage"){showSource.toggle()}
                if showSource || item.problem(in:desk.book,offline:desk.offline || run.request.offline) != nil {
                    ShortPassage(desk:desk,item:item,offline:run.request.offline || desk.offline)
                    NavigationLink("Full note · revision \(item.revision)"){
                        ShortContext(desk:desk,item:item,offline:run.request.offline || desk.offline)
                    }
                }
            } header:{Text(item.title.noteTitle+" · "+desk.book.region.label(item.format.label))}
            if item.format == .headline {titles}
            else if item.format.practice {practice}
            else {answer}
        } else {Text("The source is no longer available. Your contribution is still saved for this account.")}
        Section {
            if !run.paused {
                TimelineView(.periodic(from:.now,by:1)){clock in
                    ShortAlternatives(desk:desk,run:run,now:clock.date)
                }
                Button(turn.attempted ? "Save draft and skip":"Skip this one"){end(.skipped)}
            }
            Button("Finish early"){finish=true}
        }.disabled(recordingActive || speech.working)
            .confirmationDialog("Stop this short session?",isPresented:$finish,titleVisibility:.visible) {
                Button("Keep attempts and finish") {
                    update{session in
                        session.pause()
                        for i in session.turns.indices where session.turns[i].result == .ready {
                            session.turns[i].result=session.turns[i].attempted ? .abandoned:.skipped
                        }
                        session.finished=Date()
                    }
                }
            }
            .confirmationDialog("Send to Review?",isPresented:$submit,titleVisibility:.visible) {
                Button(includeRecording ? "Save original audio to this project and send":"Send answer to Review"){
                    desk.shortAnswer(item.id,session:run.id,includeRecording:includeRecording)
                }
            } message:{
                Text("Your answer and proposal stay separate. This won’t change the note or post a reply."+((includeRecording && recording != nil) ? " The original becomes a new audio note. People with recording access to this project may see it.":""))
            }
            .onChange(of:phase){
                if phase == .background {stopCapture("Carry closed");speech.cancel();includeRecording=false}
                else if phase != .active {capture.interrupt("Interrupted")}
            }
            .onDisappear{stopCapture("Stopped");speech.cancel();includeRecording=false}
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){_ in capture.interrupt("Interrupted")}
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)){event in
                if let code=event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                   AVAudioSession.RouteChangeReason(rawValue:code) == .oldDeviceUnavailable {capture.interrupt("Audio route changed")}
            }
    }

    private var titles:some View {
        Section("Replace only the title") {
            ForEach(item.choices,id:\.self){v in
                Button {desk.editShortWork(item.id,session:run.id){$0.response=v}} label:{
                    Label(v,systemImage:turn.response==v ? "checkmark.circle.fill":"circle")
                }
            }
            Button("Keep current title"){end(.kept)}
            Button("Review chosen title"){submit=true}.disabled(!item.choices.contains(turn.response))
        }
    }
    private var practice:some View {
        Section {
            if turn.revealed {
                LabeledContent("Your answer",value:turn.response)
                if let expected=item.expected {LabeledContent("Expected",value:expected)}
                if let check=turn.checkedAnswer {
                    Label(desk.book.region.label(check.label),systemImage:check.matched ? "checkmark.circle":"arrow.counterclockwise")
                    Button("Finish exercise"){end(check.result)}
                } else {
                    Button("Remembered"){end(.recalled)}
                    Button("Try again next time"){end(.missed)}
                }
                Text("Your answer and result stay on this device.").font(.footnote).foregroundStyle(.secondary)
            } else {
                TextField("Your answer",text:field(\.response),axis:.vertical)
                if let rule=item.rule {LabeledContent("Answer check",value:desk.book.region.label(rule.label))}
                Button("Check answer"){desk.editShortWork(item.id,session:run.id){$0.revealAnswer()}}
                    .disabled(!canAnswer || !desk.stored)
            }
        }
    }
    @ViewBuilder private var answer:some View {
        Section {
            if item.format == .citation {
                Button("The source supports this"){desk.editShortWork(item.id,session:run.id){$0.response="The source supports this claim."}}
                Button("Needs another look"){desk.editShortWork(item.id,session:run.id){$0.response="The source needs another look."}}
            }
            if item.format == .explanation,run.request.input != .type || turn.recording != nil {voice}
            TextField("Your own words",text:field(\.response),axis:.vertical).lineLimit(2...7).accessibilityIdentifier("spare.answer")
            if turn.response.utf16.count>6000 {Text("Keep your answer within 6,000 characters.")}
        } header:{Text("Your answer")}
        if item.format == .explanation {
            Section {
                if !turn.response.isEmpty {
                    Button("Use my words after this paragraph"){
                        desk.editShortWork(item.id,session:run.id){$0.rewrite=item.source+" "+turn.response}
                    }
                }
                TextField("Proposed paragraph",text:field(\.rewrite),axis:.vertical).lineLimit(2...8).accessibilityIdentifier("spare.rewrite")
                if turn.rewrite.utf16.count>100_000 {Text("Shorten the proposal before sending.")}
            } header:{Text("Optional rewrite")} footer:{Text("Leave this blank to keep the answer for review without changing the paragraph.")}
        }
        Button("Send to Review"){submit=true}.disabled(!canAnswer || recordingActive || speech.working)
    }
    @ViewBuilder private var voice:some View {
        if capture.waiting {ProgressView("Checking microphone access…")}
        else if capture.recording || capture.paused {
            Label((capture.recording ? "Recording · ":"Paused · ")+capture.duration,systemImage:"waveform").monospacedDigit()
            Button(capture.paused ? "Resume recording":"Pause recording"){if capture.paused {capture.resume()} else {capture.pause()}}
            Button("Stop recording"){capture.stop()}
        } else if let recording {
            ListenToClip(url:recording)
            Toggle("Include original audio in this project",isOn:$includeRecording)
            if speech.working {
                ProgressView("Transcribing on this device…")
                Button("Cancel transcription"){speech.cancel()}
            } else {
                Button("Transcribe on this device"){
                    Task {await speech.transcribe(recording,locale:desk.book.region.speechLocale){words in
                        guard current,let active=desk.book.spare.active,let i=active.current else {return}
                        if active.turns[i].response.isEmpty {desk.editShortWork(item.id,session:run.id){$0.response=words.text}}
                        else {transcript=words.text}
                    }}
                }
            }
            if let transcript {
                Text(transcript)
                Button("Add transcript to my answer"){
                    desk.editShortWork(item.id,session:run.id){$0.response+=" "+transcript}
                    self.transcript=nil
                }
            }
            if !speech.issue.isEmpty {Text(speech.issue)}
            Button("Detach audio and keep on device"){
                capture.clear();speech.cancel();includeRecording=false
                desk.editShortWork(item.id,session:run.id){$0.recording=nil}
            }
        } else if turn.recording != nil {
            Text("The recording is unavailable. Your written answer is still here.")
            Button("Continue without audio"){
                includeRecording=false
                desk.editShortWork(item.id,session:run.id){$0.recording=nil}
            }
        } else if run.request.input != .type {
            Button("Record answer",systemImage:"mic"){
                let inbox=desk.shortInbox
                Task {
                    await capture.begin(in:inbox)
                    guard let location=capture.location else {return}
                    guard current,desk.book.spare.active?.request.input != .type,
                          desk.book.spare.active?.paused==false,inbox.owns(location),inbox.owner==desk.account?.owner,
                          desk.editShortWork(item.id,session:run.id,{$0.recording=location.deletingPathExtension().lastPathComponent}) else {
                        capture.stop()
                        return
                    }
                }
            }
        }
        if !capture.reason.isEmpty {Text(capture.reason).font(.callout)}
    }
}

private struct ShortContext:View {
    @Bindable var desk:Desk
    let item:ShortItem
    let offline:Bool
    @State private var version:Note?
    @State private var checking=true
    var body:some View {
        List {
            if let version,item.visible(in:desk.book) {
                Section(version.title.noteTitle+" · Revision "+String(version.revision)) {
                    ReadSections(sections:version.blocks.onVisiblePages(version.pages ?? []))
                }
            } else if checking {ProgressView()}
            else {
                Text("The saved passage is available. Reconnect to read the full revision.")
                Text(item.source)
            }
        }.task {
            defer {checking=false}
            guard item.visible(in:desk.book) else {return}
            if let current=desk.book.note(item.note),current.revision==item.revision {version=current;return}
            if !offline,let older=await desk.readBound(Call(action:"revision",owner:item.owner,note:item.note,revision:item.revision))?.versionNote,
               older.id==item.note,older.revision==item.revision,older.space==item.space {version=older}
        }
    }
}
