import SwiftUI

struct MarkerEditor:View {
    @Bindable var desk:Desk
    let draft:LectureDraft
    let note:Note
    let engine:AnswerAudio
    @State private var quote=""
    @State private var matchLimit=12
    @State private var files:FileViewData?
    @State private var confirm=false
    @State private var discard=false
    private var v:LectureValue {draft.value}
    private var remote:LectureMarker? {desk.book.marker(draft.id)}
    private var conflicts:Bool {v.revision != note.revision || draft.version != (remote?.version ?? 0)}
    private var sources:[FileInfo] {(desk.account?.library?.files ?? []).filter{$0.space==draft.space}}
    private var localURL:URL? {desk.lectureInbox.shortRecording(draft.recording)}
    private func change(_ modify:(inout LectureValue)->Void) {desk.editMoment(draft.id){modify(&$0.value)}}
    private func field<T>(_ key:WritableKeyPath<LectureValue,T>)->Binding<T> {
        Binding(get:{v[keyPath:key]},set:{n in change{$0[keyPath:key]=n}})
    }
    var body:some View {
        Section {
            TextField("Marker name",text:field(\.title))
            TextField("What was unclear?",text:field(\.question),axis:.vertical).lineLimit(2...6)
            if let remote,!remote.original.isEmpty,remote.original != v.question {Text("First question · "+remote.original).font(.footnote)}
            if v.title.utf16.count>140 || v.question.utf16.count>1000 {Text("Use up to 140 characters in the name and 1,000 in the question.")}
        } header:{Text(note.title.noteTitle+" · saved here")}
        if conflicts {
            Section("The lecture changed") {
                if let remote {Text("Workspace question · "+remote.value.question)}
                Text("Keep your words and choose the current passage again. Your original marker stays as saved.")
                Button("Copy my question to a fresh marker"){copyToCurrent()}
            }
        }
        timing
        passage
        slides
        handwriting
        sound
        Section {
            Button("Save and explain",systemImage:"text.book.closed"){desk.saveMoment(draft,explain:true)}
            Button("Save marker to workspace"){desk.saveMoment(draft,explain:false)}
        } footer:{
            Text("Sends this question, references, timing and any transcript to this private project. Local audio stays here unless you sent the original separately.")
        }.disabled(conflicts || !draft.canSend || engine.occupied || desk.book.draft(note.id) != nil)
        Button("Discard this draft",role:.destructive){discard=true}
            .confirmationDialog("Discard this local marker draft?",isPresented:$discard){
                Button("Discard draft",role:.destructive){
                    if desk.changeBook({b in
                        b.school.local.removeAll{$0.id==draft.id}
                        if remote==nil {b.school.recordings.removeValue(forKey:draft.id)}
                    }) {desk.lectureSelection=remote?.id}
                }
            }
    }
    private var timing:some View {
        Section("Time and playback") {
            HStack {
                Text("Seconds")
                TextField("Seconds",value:Binding(get:{Double(v.time)/1000},set:{seconds in
                    guard seconds.isFinite else {return}
                    change{$0.time=Int((min(86400,max(0,seconds))*1000).rounded())}
                }),format:.number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
            }
            Stepper("Moment · "+v.timestamp,value:field(\.time),in:0...86_400_000,step:250)
            DisclosureGroup("Replay \(v.before/1000) s before and \(v.after/1000) s after") {
                Stepper("Before · \(v.before/1000) seconds",value:field(\.before),in:0...120_000,step:1000)
                Stepper("After · \(v.after/1000) seconds",value:field(\.after),in:1000...120_000,step:1000)
            }
            LecturePlayback(desk:desk,engine:engine,v:v,local:localURL,space:draft.space)
        }
    }
    private var passage:some View {
        Section("Source · revision \(note.revision)") {
            let text=note.blocks.filter{$0.kind=="text" && !$0.bodyText.isEmpty}
            Picker("Passage",selection:Binding(get:{v.passage?.block ?? ""},set:{id in
                quote=""
                if let b=text.first(where:{$0.key==id}) {desk.editMoment(draft.id){try $0.value.select(id,text:b.bodyText)}}
                else {change{$0.passage=nil}}
            })) {
                Text("None").tag("")
                ForEach(text,id:\.key){b in Text(String(b.bodyText.prefix(78))).tag(b.key)}
            }
            if let p=v.passage,let full=note.textBlock(p.block)?.text {
                Text(v.selected(note) ?? "Check this selection.").font(.system(.body,design:.serif)).textSelection(.enabled)
                DisclosureGroup("Choose specific words") {
                    Text(full).textSelection(.enabled)
                    TextField("Paste an exact phrase",text:$quote,axis:.vertical)
                        .onChange(of:quote){_,_ in matchLimit=12}
                    let matches=LectureValue.matches(quote,in:full,limit:matchLimit+1)
                    if !quote.isEmpty && matches.isEmpty {Text("No exact match in this passage.").font(.footnote)}
                    ForEach(matches.prefix(matchLimit)){match in
                        Button {
                            guard desk.book.note(note.id)?.revision==v.revision else {return}
                            desk.editMoment(draft.id){try $0.value.choose(match,in:full,block:p.block,words:quote)}
                        } label:{
                            VStack(alignment:.leading,spacing:4) {
                                Text(match.preview)
                                Label(match.rangeLabel,systemImage:p.start==match.id.start && p.end==match.id.end ? "checkmark.circle.fill":"text.quote")
                                    .font(.caption)
                            }
                        }.disabled(conflicts)
                    }
                    if matches.count>matchLimit {Button("Show more matches"){matchLimit+=12}}
                }
            }
        }
    }
    private var slides:some View {
        Section {
            Stepper(v.page.map{"Page \($0)"} ?? "Manual page",value:Binding(get:{v.page ?? 0},set:{n in change{$0.page=n==0 ? nil:n}}),in:0...100_000)
            Picker("Slides or reading",selection:Binding(get:{v.slide?.file ?? ""},set:{key in
                files=nil
                let file=sources.first{$0.file==key}
                change{$0.slide=file.map{.init(file:$0.file,revision:$0.revision,part:0)}}
            })){
                Text("None").tag("")
                ForEach(sources.filter{$0.kind != "audio"}){f in Text(f.name).tag(f.file)}
            }
            if let slide=v.slide {
                if let doc=files,doc.meta.file==slide.file,doc.meta.revision==slide.revision,let lines=doc.details?.locations,!lines.isEmpty {
                    Picker("Location",selection:Binding(get:{slide.part},set:{part in
                        change{$0.slide=LectureValue.Slide(file:slide.file,revision:slide.revision,part:part);$0.page=lines[part].page ?? v.page}
                    })){
                        ForEach(Array(lines.enumerated()),id:\.offset){i,line in Text(line.label+" · "+String(line.text.prefix(35))).tag(i)}
                    }
                    if lines.indices.contains(slide.part) {Text(lines[slide.part].text).lineLimit(10).textSelection(.enabled)}
                } else {
                    Text("Select a readable location. A manual page number works without a file.").font(.footnote)
                    Button("Reload slide text"){Task {await read(slide)}}
                }
                Button("Detach slide"){change{$0.slide=nil};files=nil}
            }
        } header:{Text("Slides")} footer:{Text("Your original reading stays in Files & sources.")}
        .task(id:v.slide?.file){if let slide=v.slide {await read(slide)}}
    }
    private func read(_ slide:LectureValue.Slide) async {
        files=await desk.readFile(draft.space,slide.file,slide.revision)
    }
    @ViewBuilder private var handwriting:some View {
        let pages=(note.pages ?? []).filter{!$0.removed}.sorted{$0.rank<$1.rank}
        if !pages.isEmpty {
            Section {
                Picker("Sheet",selection:Binding(get:{v.ink?.page ?? ""},set:{key in
                    let page=pages.first{$0.id==key}
                    change{$0.ink=page.map{.init(page:$0.id,stamp:$0.stamp,x:0,y:0,width:1000,height:1000)}}
                })){
                    Text("None").tag("")
                    ForEach(Array(pages.enumerated()),id:\.element.id){i,s in Text(s.label.isEmpty ? "Sheet \(i+1)":s.label).tag(s.id)}
                }
                if let ink=v.ink,let sheet=pages.first(where:ink.current) {
                    LectureInk(sheet:sheet,region:ink){new in change{$0.ink=new}}
                }
            } header:{Text("Handwritten region")} footer:{Text("Drag to mark an area. Your strokes stay editable on the original page.")}
        }
    }
    private var sound:some View {
        Section {
            if let url=localURL {
                if engine.recognition.working {Button("Stop transcription"){engine.stop()}}
                else {
                    Button("Transcribe this window here"){Task {await transcribe(url)}}
                        .disabled(engine.occupied || draft.preview != nil || !localAudioSelected)
                    if !engine.recognition.issue.isEmpty {Text(engine.recognition.issue)}
                }
                if v.audio==nil {
                    Button("Send original recording to project"){confirm=true}.disabled(desk.busy)
                        .confirmationDialog("Send the entire clip to this project?",isPresented:$confirm,titleVisibility:.visible) {
                            Button("Send full recording"){Task {await desk.attachLectureClip(draft.id)}}
                        } message:{Text("The original file will be available to this workspace, including other signed-in devices. No speech service is contacted.")}
                }
            }
            let audio=sources.filter{$0.kind=="audio"}
            if !audio.isEmpty || v.audio != nil {
                Picker("Project audio",selection:Binding(get:{v.audio?.file ?? ""},set:{key in
                    let sound=audio.first{$0.file==key}
                    change{$0.audio=sound.map{.init(file:$0.file,revision:$0.revision)}}
                })){
                    Text("None").tag("")
                    ForEach(audio){file in Text(file.name+" · "+String(file.file.prefix(5))).tag(file.file)}
                }
                if v.audio != nil {Button("Detach project audio"){change{$0.audio=nil}}}
            }
            if v.recordedHere==true || v.audio != nil || v.transcript != nil {
                TextField("Your confirmed transcript",text:Binding(get:{v.transcript ?? ""},set:{text in change{$0.transcript=text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil:text}}),axis:.vertical).lineLimit(2...8)
                if (v.transcript?.utf16.count ?? 0)>3500 {Text("Keep this window under 3,501 characters.")}
            }
            transcriptReview
        } header:{Text("Recording and transcript")}
    }
    private var localAudioSelected:Bool {
        guard let audio=v.audio else {return true}
        guard let record=desk.book.school.clips.first(where:{$0.id==draft.recording && $0.note==draft.note && $0.space==draft.space}),
              let hash=record.checksum,record.file==audio.file else {return false}
        return sources.contains{$0.file==audio.file && $0.revision==audio.revision && $0.digest==hash}
    }
    @ViewBuilder private var transcriptReview:some View {
        if !localAudioSelected && localURL != nil {
            Text("Detach the other recording to transcribe this device’s clip.").font(.footnote)
        }
        if let candidate=draft.preview {
            Label("Transcript preview",systemImage:"text.quote").font(.headline)
            Text(candidate.window.timestamp).monospacedDigit()
            Text(candidate.text).textSelection(.enabled)
            if candidate.window==LectureWindow(v) && localAudioSelected {
                Button("Use these words"){desk.editMoment(draft.id){try $0.acceptPreview()}}
            } else {Text("The playback window changed. Check the new time before transcribing again.")}
            Button("Discard preview"){desk.editMoment(draft.id){$0.preview=nil}}
        }
        if draft.needsTimingCheck {
            Label("Check transcript timing",systemImage:"exclamationmark.triangle").font(.headline)
            if let prior=draft.confirmedWindow {
                LabeledContent("Previous marker",value:prior.timestamp)
                LabeledContent("Current marker",value:v.timestamp)
            }
            Text("The recording or playback window changed. Check the words or remove the transcript before sending.")
                .font(.footnote)
            if v.audio != nil || v.recordedHere==true {
                Button("Confirm words for this window"){desk.editMoment(draft.id){try $0.confirmWindow()}}
                    .disabled(!v.valid || draft.preview != nil || engine.occupied)
            }
        }
    }
    private func transcribe(_ url:URL) async {
        let snapshot=draft
        guard localAudioSelected,localURL==url,desk.lectureInbox.owns(url),!desk.locked,
              desk.session?.expired==false,desk.panel == .lecture,desk.lectureSelection==snapshot.id else {return}
        await engine.recognition.transcribe(url,locale:desk.book.region.speechLocale){[weak desk] words in
            guard let desk,!desk.locked,desk.session?.expired==false,desk.lectureInbox.owns(url),
                  desk.panel == .lecture,desk.lectureSelection==snapshot.id,
                  desk.book.localMoment(snapshot.id)==snapshot else {return}
            if snapshot.value.segment(words) != nil {desk.editMoment(snapshot.id){try $0.preparePreview(words)}}
            else {desk.message="No clear words fit this window. Adjust the times or enter the words yourself."}
        }
    }
    private func copyToCurrent(){
        var key:String?
        if desk.changeBook({b in
            key=try b.markMoment(note:note.id,at:Double(v.time)/1000,clip:draft.recording,page:v.page)
            b.school.local[0].value.question=v.question
            b.school.local[0].value.title=v.title
        }) {desk.lectureSelection=key}
    }
}
