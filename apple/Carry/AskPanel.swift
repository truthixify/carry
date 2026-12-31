import SwiftUI
import AVFAudio

extension Conversation {
    // Dismissing a sheet should not discard an unfinished request or a
    // selected passage when the same saved revision is opened again.
    func canReopen(in book:Notebook,project:String?,note:String?,at date:Date=Date())->Bool {
        guard usable(book,at:date) else {return false}
        guard let project else {return note==nil}
        return scope.spaces==[project] && scope.note==note
    }
}

extension Desk {
    func showAsk(space:String?=nil,note:String?=nil) {
        guard account != nil,!locked else {return}
        let permitted=AskScope.permitted(book)
        let requested=space ?? book.note(note)?.space
        let active=requested ?? self.space?.id ?? permitted.first?.id
        if conversation?.canReopen(in:book,project:requested,note:note) != true {
            let available=active.flatMap{a in permitted.first{$0.id==a}}
            let selection=AskScope(book,spaces:available.map{[$0.id]} ?? [],note:available==nil ? nil:note)
            conversation=Conversation(scope:selection)
        }
        panel = .ask
    }
    func setAskScope(_ spaces:Set<String>,note:String?=nil,block:String?=nil) {
        guard !locked else {return}
        conversation=Conversation(scope:AskScope(book,spaces:spaces,note:note,block:block))
    }
    func recordOutcome(_ turn:AskTurn,_ message:String) {
        guard var context=conversation,context.usable(book),turn.scope==context.scope,
              let i=context.turns.firstIndex(where:{$0.id==turn.id}) else {return}
        context.turns[i].outcome=message;conversation=context
    }
    func startInGap(_ turn:AskTurn,expected:GapOffer) {
        guard conversation?.visible==turn.id,conversation?.usable(book)==true,!locked else {return}
        let fresh=GapOffer(book,scope:turn.scope,zone:turn.zone,offline:offline)
        guard turn.zone==AgendaSelection(book).zone,fresh.meeting==expected.meeting,fresh.choice==expected.choice,
              let item=fresh.choice,item.minutes<=fresh.minutes else {
            message="Your schedule or available material changed. Check again.";return
        }
        switch item {
        case .short(let short):
            var plan=ShortPlan(.init(minutes:item.minutes,input:.type,selected:[short.space],offline:offline),book:book)
            guard book.spare.active==nil,short.problem(in:book,offline:offline)==nil else {return}
            plan.selected=[short];plan.reserved=short.seconds
            if changeBook({$0.spare.runs.insert(ShortSession(plan),at:0)}) {
                recordOutcome(turn,"Started one item in Spare Five.");panel = .spare
            }
        case .practice(let q):
            recordOutcome(turn,"Opened the prepared question.");showPractice(card:q.id)
        case .task(let task):
            guard let id=task.value.note,book.note(id)?.space==task.space,book.draft(id)==nil else {return}
            select(id);recordOutcome(turn,"Opened the linked note.");panel=nil
        }
    }
}

struct AskPanel:View {
    @Bindable var desk:Desk
    @State private var mic=VoiceCapture()
    @State private var speech=DeviceSpeech()
    @State private var status=""
    @State private var clearing=false
    @State private var now=Date()
    @State private var capture:DeviceInbox?
    @State private var pendingSpeech:Task<Void,Never>?
    @AppStorage("AskCarrySpokenRequests") private var spokenRequests=true
    @Environment(\.scenePhase) private var phase
    private var allowed:[Space] {AskScope.permitted(desk.book)}
    private var c:Conversation? {desk.conversation}
    private var scope:AskScope? {c?.scope}
    private var input:Binding<String> {Binding(get:{c?.text ?? ""},set:{text in
        if capture != nil || mic.inProgress || speech.working {stop("Switched to typing.")}
        desk.conversation?.typeRequest(text)
    })}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if !desk.locked,let account=desk.account {
                scopeControls(account)
                if let c,c.usable(desk.book,at:now) {
                    if c.paused {
                        Button("Resume conversation",systemImage:"play"){desk.conversation?.paused=false}
                    } else {
                        composer
                        if let turn=c.turns.last,turn.id==c.visible,turn.scope==c.scope {
                            AskResult(desk:desk,turn:turn).id(turn.id)
                        }
                    }
                    if !c.turns.isEmpty {history(c)}
                    Section {
                        if !c.paused {
                            Button("Pause conversation",systemImage:"pause"){
                                stop();desk.conversation?.paused=true
                            }
                        }
                        Button("Clear conversation",role:.destructive){clearing=true}
                        Text("This session stays in memory on this device. It clears after 15 minutes of inactivity, a change of scope or sign-out.").font(.footnote)
                    }
                } else if allowed.isEmpty {
                    Text("There are no included projects. Review the exclusions in Project memory and the day planner.")
                } else {
                    Text("Choose a project to start. Reconnect if your offline access needs renewal.")
                }
            }
        }
        .task(id:phase){
            guard phase == .active else {stop();return}
            while !Task.isCancelled {
                let check=Date()
                if check.timeIntervalSince(now)>=15 {now=check}
                if let c,!c.usable(desk.book,at:check),!c.scope.spaces.isEmpty {
                    stop()
                    desk.setAskScope([])
                }
                if mic.recording && mic.elapsed>=59 {finish()}
                do {try await Task.sleep(for:.seconds(1))} catch {return}
            }
        }
        .onChange(of:scope){_,_ in stop()}
        .onChange(of:spokenRequests){_,enabled in if !enabled {stop()}}
        .onChange(of:desk.locked){_,lock in if lock {stop()}}
        .onChange(of:speech.issue){_,issue in if !issue.isEmpty {stop("On-device transcription is unavailable. Type your request to continue.")}}
        .onChange(of:mic.reason){_,problem in if !problem.isEmpty {stop("Recording stopped. You can type instead.")}}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){_ in
            if mic.inProgress {stop("Recording interrupted. Your typed words are still here.")}
        }
        .onDisappear{stop()}
        .confirmationDialog("Clear this conversation and unsent words?",isPresented:$clearing,titleVisibility:.visible){
            Button("Clear conversation",role:.destructive){stop();desk.setAskScope(scope?.spaces ?? [])}
        }
    }
    private func scopeControls(_ a:Account)->some View {
        Section {
            Picker("Project",selection:Binding(get:{scope?.spaces.isEmpty==true ? "":scope?.spaces.count==1 ? scope?.spaces.first ?? "":" "},set:{id in
                if id==" " {desk.setAskScope(Set(allowed.map(\.id)))} else {desk.setAskScope([id])}
            })){
                if scope?.spaces.isEmpty==true {Text("Choose a project").tag("")}
                Text("All included projects").tag(" ")
                ForEach(allowed){p in Text(p.display(in:a.spaces)).tag(p.id)}
            }
            if let scope,scope.valid(desk.book,at:now) {
                let candidates=a.notes.filter{scope.spaces.contains($0.space)}
                Picker("Source",selection:Binding(get:{scope.note},set:{id in desk.setAskScope(scope.spaces,note:id)})) {
                    Text("Current saved material").tag(nil as String?)
                    ForEach(candidates){n in Text(n.title.noteTitle+" · v\(n.revision)").tag(Optional(n.id))}
                }
                if let id=scope.note,let n=desk.book.note(id) {
                    let options=n.blocks.filter{$0.kind=="text" && !$0.bodyText.isEmpty}
                    if options.count>1 {
                        Picker("Passage",selection:Binding(get:{scope.block},set:{desk.setAskScope(scope.spaces,note:id,block:$0)})) {
                            Text("Whole note").tag(nil as String?)
                            ForEach(options,id:\.key){b in Text(String(b.bodyText.prefix(62))).tag(Optional(b.key))}
                        }
                    }
                    if let selected=scope.checkedPassage(in:desk.book,at:now),
                       let words=LectureValue(revision:n.revision,passage:selected).selected(n) {
                        Label("Selected in this conversation",systemImage:"text.quote").font(.footnote)
                        Text(words).font(.system(.body,design:.serif)).textSelection(.enabled)
                        Button("Start a Lost Here question"){desk.questionAboutSelection()}
                            .disabled(c?.paused==true || mic.inProgress || capture != nil || speech.working)
                        Button("Use the whole note"){desk.setAskScope(scope.spaces,note:id)}
                    }
                    if desk.book.draft(id) != nil {Text("This note has a newer draft. Responses use the saved revision.")}
                }
                if let project=scope.spaces.first,scope.spaces.count==1,let preference=desk.book.memory?.preference(project) {
                    Text("Remembered preference · \(preference.minutes) minutes per study block").font(.footnote)
                }
            }
        } footer:{
            Text("Changing the source clears this conversation. Excluded projects stay out. Private events only reserve time.")
        }
    }
    private var composer:some View {
        Section {
            TextField("Ask about your work",text:input,axis:.vertical).lineLimit(2...6)
                .accessibilityIdentifier("ask.request")
            if mic.recording {
                Button("Stop and transcribe · "+mic.duration,systemImage:"stop.circle"){finish()}
            } else if mic.waiting || speech.working || capture != nil {
                ProgressView(mic.waiting ? "Waiting for microphone…":"Transcribing on this device…")
                Button("Cancel speech"){stop("You can keep typing.")}
            } else if spokenRequests {
                Button("Speak a request",systemImage:"mic"){record()}
            }
            if !status.isEmpty {Text(status).font(.footnote)}
            Button("Ask",systemImage:"arrow.up.circle.fill") {
                guard var next=c else {return}
                do {try next.ask(in:desk.book);desk.conversation=next;desk.message="";status=""}
                catch {desk.message="Check the selected project and your request."}
            }.disabled(input.wrappedValue.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ||
                       input.wrappedValue.utf16.count>1000 || capture != nil || mic.inProgress || speech.working)
            if let turn=c?.turns.last,c?.visible==turn.id {
                Button("Cancel suggestion"){desk.conversation?.visible=nil}
            }
            DisclosureGroup("Input settings"){
                Toggle("Allow spoken requests on this device",isOn:$spokenRequests)
            }
            DisclosureGroup("Try a request"){
                ForEach(AskIntent.requests(in:desk.book.region.locale.language.languageCode?.identifier ?? "en"),id:\.self){line in
                    Button(line){input.wrappedValue=line;desk.conversation?.input="Typed"}
                }
            }
        } header:{Text(c?.input ?? "Typed")} footer:{
            Text("Speak for up to a minute, then check your words before asking. Audio stays here and is discarded after transcription or cancellation.")
        }
    }
    private func history(_ c:Conversation)->some View {
        DisclosureGroup("This conversation · \(c.turns.count)") {
            ForEach(c.turns.reversed()){t in
                VStack(alignment:.leading,spacing:5){
                    Text(t.request)
                    Text(t.input+" · "+t.at.formatted()).font(.footnote).foregroundStyle(.secondary)
                    if let outcome=t.outcome {Text(outcome).font(.callout)}
                    Button("Correct or ask again"){desk.conversation?.correct(t)}.buttonStyle(.borderless)
                }
            }
        }
    }
    private func record() {
        guard spokenRequests,!mic.inProgress,!speech.working,capture==nil,let session=desk.session,
              c?.usable(desk.book)==true else {return}
        status=""
        do {try DeviceInbox.clearRequests(for:session,files:desk.files)}
        catch {status="Couldn’t clear a temporary recording. Type your request instead.";return}
        let files=DeviceInbox(session:session,root:desk.files.directory,assistant:true,window:desk.files.window)
        capture=files
        pendingSpeech=Task {
            guard !Task.isCancelled,desk.panel == .ask,phase == .active,desk.session==session,
                  c?.usable(desk.book)==true else {return}
            await mic.begin(in:files)
            if !Task.isCancelled,!mic.inProgress {stop("Microphone unavailable. You can keep typing.")}
        }
    }
    private func finish() {
        guard mic.recording,let url=mic.location,let before=scope else {return}
        mic.stop()
        pendingSpeech=Task {
            guard !Task.isCancelled,desk.panel == .ask,phase == .active,scope==before else {return}
            await speech.transcribe(url,locale:desk.book.region.speechLocale) {words in
                guard desk.panel == .ask,phase == .active,scope==before,desk.conversation?.usable(desk.book)==true else {stop();return}
                let warning=desk.conversation?.insert(words)
                stop(warning ?? "Check the words before asking.")
            }
            if !Task.isCancelled,!speech.issue.isEmpty {stop("On-device transcription is unavailable. Type your request to continue.")}
        }
    }
    private func stop(_ detail:String="") {
        pendingSpeech?.cancel()
        pendingSpeech=nil
        speech.cancel()
        let url=mic.location
        mic.clear();status=detail
        if let url,capture?.owns(url)==true,FileManager.default.fileExists(atPath:url.path) {
            do {try FileManager.default.removeItem(at:url)} catch {status="Couldn’t clear the temporary audio. Check device storage."}
        }
        capture=nil
    }
}
