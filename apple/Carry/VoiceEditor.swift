import SwiftUI
import UniformTypeIdentifiers

struct VoiceEditor:View {
    @Bindable var desk:Desk
    let draft:VoiceDraft
    let engine:AnswerAudio
    @Binding var language:String
    @State private var remote:VoiceTurn?
    private struct Removal {
        let draft:VoiceDraft
        let key:String?
    }
    @State private var removal:Removal?
    @State private var consent=false
    private var item:ShortItem {draft.item}
    private var clip:URL? {desk.voiceInbox.shortRecording(draft.turn.recording)}
    private var issue:String? {draft.problem(desk.book)}
    private var mic:VoiceCapture {engine.mic}
    private var editing:Bool {issue==nil && draft.canEdit}
    private func field(_ path:WritableKeyPath<ShortTurn,String>)->Binding<String> {
        Binding(get:{draft.turn[keyPath:path]},set:{text in
            desk.editVoice(item.id){v in if v.canEdit {v.turn[keyPath:path]=text}}
        })
    }
    var body:some View {
        context
        if editing || !draft.takes.isEmpty {recording}
        if !draft.lines.isEmpty {
            Section("Local transcript history") {
                ForEach(Array(draft.lines.enumerated().reversed()),id:\.offset){index,line in
                    VoiceTranscript(line:line,index:index,play:playback(line),
                        choose:editing ? {desk.editVoice(item.id){$0.turn.response=line.text}}:nil)
                }
            }
        }
        answer
        if draft.submission != nil || desk.voiceIndex.contains(where:{$0.id==item.id}) || clip != nil && editing {
            VoiceCloud(desk:desk,id:item.id,space:item.space,language:language,engine:engine,remote:$remote)
        }
        Section {
            if let id=draft.turn.decision {
                Button("Open review"){desk.inbox(id)}
            } else if draft.pending != nil {
                Text("The receipt hasn’t arrived. Check the same submission to avoid sending twice.")
                Button("Check submission"){Task {await desk.sendVoice(item.id)}}
                Button("Find in Review"){desk.inbox()}
            } else if editing {
                if let edition=draft.remoteEdition {
                    Text("Linked to connected transcript \(edition). Keep the service copy available through review.").font(.footnote)
                    if remote?.transcripts.last?.text != draft.words {Text("Check the connected receipt and save your correction first.")}
                }
                Button("Send to Review",systemImage:"arrow.up.circle"){Task {await desk.sendVoice(item.id,linked:remote)}}
                    .disabled(engine.occupied || desk.busy || (try? draft.proposal(in:desk.book,linked:remote))==nil)
            } else if let n=desk.book.note(item.note),let account=desk.account,n.textBlock(item.block) != nil {
                Button("Start again with the latest passage") {
                    if let next=ShortItem(account:account,note:n,block:item.block,format:.explanation,prompt:item.prompt,seconds:60) {
                        engine.stop();desk.startVoice(next)
                    }
                }.disabled(item.question != nil || engine.occupied)
            }
        } footer:{Text("Only the answer, question, references and proposed wording go to Review. Applying a change takes a separate approval.")}
        Section {
            Button("Delete local answer",role:.destructive){removal=Removal(draft:draft,key:nil)}
                .disabled(engine.occupied || draft.pending != nil)
        } footer:{Text("Local answers stay here until you remove them. Removing this draft leaves any review history and connected copies in place.")}
        .confirmationDialog("Remove from this device?",
            isPresented:Binding(get:{removal != nil},set:{if !$0 {removal=nil}}),
            titleVisibility:.visible,presenting:removal){selection in
            Button(selection.key==nil ? "Delete local answer":"Delete recording",role:.destructive) {
                guard !engine.occupied else {return}
                let saved:Bool
                if let key=selection.key {
                    saved=desk.removeVoiceTake(selection.draft,key:key)
                    if saved {engine.stop();mic.clear();consent=false}
                } else {saved=desk.deleteVoiceHere(selection.draft)}
                if !saved && desk.stored {desk.message=String(localized:"The answer changed. Review the recordings again.")}
            }
        } message:{choice in
            if choice.key==nil {Text("This removes the local answer and its recordings. Shared copies and review history stay in place.")}
            else {Text("This recording will be removed. Your words and saved transcript versions stay here.")}
        }
    }
    private var context:some View {
        Section {
            Text(item.prompt).font(.title3.weight(.medium))
            DisclosureGroup("Passage · revision \(item.revision)") {
                Text(item.source).font(.system(.body,design:.serif)).textSelection(.enabled)
                if !draft.references.isEmpty {Text("\(draft.references.count) linked citations")}
                if issue != nil,let current=desk.book.note(item.note)?.textBlock(item.block)?.text {
                    Text("Latest passage").font(.headline)
                    Text(current).font(.system(.body,design:.serif))
                }
            }
            if let issue {Text(issue).foregroundStyle(.secondary)}
            if engine.playing {Button("Stop playback",role:.destructive){engine.stop()}}
            else {Button("Read question aloud",systemImage:"speaker.wave.2"){engine.speak(item.prompt,language:language)}.disabled(engine.occupied)}
        } header:{
            Text((desk.account?.spaces.first(where:{$0.id==item.space})?.title ?? "")+" · "+item.title.noteTitle)
        }
    }
    @ViewBuilder private var recording:some View {
        Section {
            VoiceLanguage(language:$language).disabled(engine.occupied)
            if mic.recording || mic.paused || mic.waiting {
                Label((mic.paused ? "Paused":engine.phase)+" · "+mic.duration,systemImage:"mic.fill").monospacedDigit()
                if mic.recording {Button("Pause"){mic.pause()}}
                if mic.paused {Button("Resume"){mic.resume()}}
                Button("Stop recording",role:.destructive){engine.stop("Stopped. Check your local recording.")}
            } else {
                if let selected=draft.turn.recording {
                    if clip != nil {
                        Label("Recording saved here",systemImage:"checkmark.circle")
                        Button("Play selected recording",systemImage:"play.fill"){play(selected,at:0)}.disabled(engine.occupied)
                        if editing {
                            if engine.recognition.working {Button("Stop transcription"){engine.stop()}}
                            else {Button("Transcribe on this device"){engine.transcribe(desk,draft,language:language)}.disabled(engine.occupied)}
                        }
                    } else {Text("The selected recording is missing. Your words are still here.")}
                    if let other=draft.otherTake {
                        if desk.voiceInbox.shortRecording(other) != nil {
                            Button("Play other recording",systemImage:"play.circle"){play(other,at:0)}.disabled(engine.occupied)
                            if editing && draft.canChangeTake {
                                Button("Use other recording") {
                                    if desk.chooseOtherTake(draft) {engine.stop();mic.clear();consent=false}
                                    else {desk.message=String(localized:"The answer changed. Review the recordings again.")}
                                }.disabled(engine.occupied)
                            }
                        } else {Text("The other recording is missing.")}
                        Text("Only the selected recording can be transcribed or sent. Switching keeps both recordings and your edits.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if draft.canChangeTake {
                            Button("Delete other recording",role:.destructive){removal=Removal(draft:draft,key:other)}
                                .disabled(engine.occupied)
                        }
                    }
                    if draft.canChangeTake {
                        Button("Delete selected recording",role:.destructive){removal=Removal(draft:draft,key:selected)}
                            .disabled(engine.occupied)
                    }
                }
                if editing && draft.canChangeTake && draft.otherTake==nil {
                    VoiceMemoPicker(desk:desk,draft:draft,engine:engine)
                    Toggle("I have permission to record",isOn:$consent)
                    if draft.turn.recording != nil {
                        Button("Record another take",systemImage:"mic.fill"){
                            engine.record(desk,draft,retake:true);consent=false
                        }.disabled(!consent || engine.occupied)
                        Text("Your first recording stays selected until you choose the new one.").font(.footnote)
                    } else {
                        Button("Record here",systemImage:"mic.fill"){engine.record(desk,draft);consent=false}.disabled(!consent || engine.occupied)
                    }
                }
            }
            if !mic.reason.isEmpty {Text(mic.reason).font(.callout)}
        } footer:{Text("Up to 10 minutes. Audio stays here unless you send a separate copy. You can type at any time.")}
    }
    @ViewBuilder private var answer:some View {
        Section {
            TextField("Type or correct your answer",text:field(\.response),axis:.vertical).lineLimit(2...8).disabled(!editing)
            if draft.words.utf16.count>6000 {Text("Keep the answer within 6,000 characters.")}
            if !draft.words.isEmpty {
                Button("Read answer aloud",systemImage:"speaker.wave.2"){engine.speak(draft.words,language:language)}.disabled(engine.occupied)
                if editing,let anchor=ProjectMemoryAnchor(answer:draft,in:desk.book) {
                    NavigationLink("Check project sources") {
                        ProjectMemoryView(desk:desk,anchor:anchor).navigationTitle("Check sources")
                    }.disabled(engine.occupied || desk.offline)
                }
                if editing {
                    Button("Save version here") {
                        let line=VoiceLine(text:draft.words,by:"My correction",at:Date().alertMS)
                        desk.editVoice(item.id){try $0.addLine(line)}
                    }.disabled(draft.lines.last?.text==draft.words || draft.words.utf16.count>6000 || draft.lines.count>=40)
                    if draft.turn.rewrite.isEmpty {
                        Button("Propose adding after the passage") {
                            desk.editVoice(item.id){$0.turn.rewrite=item.source+" "+draft.words}
                        }
                    }
                }
            }
        } header:{Text("Your answer")}
        Section {
            TextField("Optional new paragraph wording",text:field(\.rewrite),axis:.vertical).lineLimit(2...8).disabled(!editing)
            if let citation=draft.citation {
                if citation.matches(draft,in:desk.book),let file=AnswerCitation.file(citation.source,space:item.space,in:desk.book) {
                    Label(file.name+" · v"+file.revision,systemImage:"quote.opening").font(.footnote)
                    NavigationLink("Check proposed citation") {
                        PassageScreen(desk:desk,space:item.space,source:citation.source)
                    }.disabled(desk.offline)
                    Text("Approval adds a citation to the new words. It stays in the note even if you forget the saved passage.").font(.footnote)
                } else {
                    Text("The answer or source changed. Remove the proposed citation and check the current passage.").font(.footnote)
                }
                if editing {
                    Button("Remove proposed citation") {
                        desk.editVoice(item.id){v in
                            guard v==draft,v.canEdit else {throw CarryIssue.unconfirmed}
                            v.citation=nil
                        }
                    }
                }
            }
            if draft.turn.rewrite.isEmpty {Text("The original paragraph will stay as written.").font(.footnote)}
        } header:{Text("Proposed edit")}
    }
    private func playback(_ line:VoiceLine)->((Double)->Void)? {
        guard let key=line.recording,draft.takes.contains(key),desk.voiceInbox.shortRecording(key) != nil else {return nil}
        return {at in play(key,at:at)}
    }
    private func play(_ key:String,at:Double) {
        guard !engine.occupied,!desk.locked,desk.session?.expired==false,desk.book.voice(item.id)?.takes.contains(key)==true,
              let url=desk.voiceInbox.shortRecording(key),let bytes=try? Data(contentsOf:url) else {
            desk.message="Check this recording on the device that saved it.";return
        }
        engine.play(bytes,at:at)
    }
}
struct VoiceTranscript:View {
    let line:VoiceLine
    let index:Int
    let play:((Double)->Void)?
    let choose:(()->Void)?
    var body:some View {
        DisclosureGroup("Version \(index+1) · "+line.by) {
            Text(line.text).textSelection(.enabled)
            Text(line.at.asDate,style:.time).font(.footnote)
            if let delay=line.delay {Text("Transcribed in "+String(format:"%.1f s",delay)).font(.footnote)}
            if let choose {Button("Use these words",action:choose)}
            if let parts=line.parts,!parts.isEmpty {
                if !line.uncertain.isEmpty {Text("Check \(line.uncertain.count) uncertain words.").font(.footnote)}
                if let play {
                    NavigationLink("Play from a word") {
                        List(Array(parts.enumerated()),id:\.offset){_,p in
                            Button {play(p.at)} label:{
                                HStack {
                                    Text(String(format:"%d:%02d",Int(p.at)/60,Int(p.at)%60)).monospacedDigit()
                                    Text(p.words)
                                    if p.confidence<0.75 {Image(systemName:"questionmark.circle").accessibilityLabel("Uncertain word")}
                                }
                            }
                        }.navigationTitle("Recording")
                    }
                }
            }
        }
    }
}


private struct VoiceMemoPicker:View {
    @Bindable var desk:Desk
    let draft:VoiceDraft
    let engine:AnswerAudio
    @State private var choosing=false
    @State private var reading=false
    @State private var preview:ImportedVoiceTake?
    @State private var expected:VoiceDraft?
    @State private var issue=""
    @State private var generation=UUID()
    @Environment(\.scenePhase) private var phase
    var body:some View {
        // A Form distributes Group modifiers over individual rows. Keep
        // the importer alive when its button changes into a progress view.
        VStack(alignment:.leading,spacing:12) {
            if reading {ProgressView("Checking recording…")}
            else if let preview,let expected,expected==draft {
                Text(preview.name+" · \(preview.seconds) s").font(.headline)
                Text("Add only audio to this answer on this device. Use a recording you have permission to share.").font(.footnote)
                if engine.playing {Button("Stop preview"){engine.stop()}}
                else {Button("Preview recording"){engine.play(preview.data)}.disabled(engine.occupied)}
                Button("Add recording here") {
                    guard desk.importVoiceTake(preview,for:expected) else {
                        issue="The answer or storage changed. Check this draft before trying again."
                        return
                    }
                    clear()
                }.disabled(engine.occupied || desk.busy)
                Button("Cancel import",role:.cancel){engine.stop();clear()}
            } else {
                Button("Choose a voice memo",systemImage:"folder") {
                    expected=draft;issue="";choosing=true
                }.disabled(engine.occupied || desk.busy)
            }
            if !issue.isEmpty {Text(issue).font(.footnote)}
        }
        .buttonStyle(.borderless)
        .fileImporter(isPresented:$choosing,allowedContentTypes:[.mpeg4Audio]) {result in
            guard let url=try? result.get(),let selected=expected,selected==draft else {clear();return}
            let token=generation
            reading=true
            Task {
                let value=await Task.detached {try? ImportedVoiceTake(url:url)}.value
                guard generation==token else {return}
                reading=false
                guard desk.book.voice(selected.id)==selected,!desk.locked,desk.session?.owner==selected.item.owner else {clear();return}
                guard let value else {
                    clear();issue="Choose a playable M4A voice memo under 8 MB, up to 10 minutes."
                    return
                }
                preview=value
            }
        }
        .onChange(of:desk.session){_,_ in clear()}
        .onChange(of:desk.locked){_,locked in if locked {clear()}}
        .onChange(of:draft){_,next in if expected != nil && expected != next {clear()}}
        .onChange(of:phase){_,next in if next == .background {clear()}}
        .onDisappear {if !choosing {clear()}}
    }
    private func clear() {
        generation=UUID();expected=nil;reading=false;preview=nil;issue=""
    }
}
