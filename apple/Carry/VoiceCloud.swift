import SwiftUI

// Service copies are fetched on demand. Only an explicit choice to use a
// transcript copies its words into the device draft.
struct VoiceCloud:View {
    @Bindable var desk:Desk
    let id,space:String
    let language:String
    let engine:AnswerAudio
    @Binding var remote:VoiceTurn?
    @State private var fetched:VoiceTurn?
    @State private var days=1
    @State private var confirm=""
    @State private var reviewed:VoiceDraft?
    @State private var reviewedLanguage:String?
    private var destinationLanguage:String? {SpeechLanguage.service(language)}
    @State private var active=""
    @State private var sent=UUID()
    @State private var notice=""
    private var draft:VoiceDraft? {desk.book.voice(id)}
    private var access:SpeechAccess? {desk.account?.library?.speech}
    private var listed:VoiceIndex? {desk.voiceIndex.first(where:{$0.id==id && $0.space==space})}
    private var latest:VoiceTurn? {
        guard let t=fetched ?? remote,t.info.available(desk.book),t.info.version>=listed?.version ?? 0 else {return nil}
        return t
    }
    private var info:VoiceIndex? {latest?.info ?? listed}
    private var clip:URL? {desk.voiceInbox.shortRecording(draft?.turn.recording)}
    private var duration:Int {Int(ceil(info?.seconds ?? 0))}
    private var waiting:Bool {!active.isEmpty}
    var body:some View {
        Section {
            if !notice.isEmpty {Text(notice)}
            if waiting {ProgressView(active)}
            if let info {
                Text(info.status+" · "+String(duration)+" s")
                Text("Service copy expires "+info.expires.asDate.formatted()).font(.footnote)
            }
            if info != nil || draft?.submission != nil {
                Button("Check receipt"){request(["kind":.string("read"),"include":.string("details")])}.disabled(waiting)
                if let turn=latest {details(turn)}
                else if info==nil,let submission=draft?.submission,clip != nil {
                    Text("Delivery is unconfirmed. A retry uses the original clip, retention and request.")
                    Button("Retry sending this copy"){reviewed=draft;confirm="retry"}.disabled(waiting || access==nil || engine.occupied)
                    Text("\(submission.days) day retention · "+submission.language).font(.footnote)
                }
                Button("Withdraw and remove service copy",role:.destructive){confirm="withdraw"}.disabled(active=="Withdrawing")
            } else if draft?.archived==true {Text("This receipt is closed. Prepare a new answer to send another clip.").font(.footnote)}
            else if let access,let draft,clip != nil {
                DisclosureGroup("Send a copy to Carry") {
                    Text("Your recording, question and destination references go to your private workspace. Transcription requires a separate confirmation.")
                    Picker("Keep for",selection:$days){Text("1 day").tag(1);Text("7 days").tag(7);Text("30 days").tag(30)}
                    Text("\(access.seconds) seconds of transcription left today.").font(.footnote)
                    if let destinationLanguage {
                        LabeledContent("Transcription") {
                            if destinationLanguage=="multi" {Text("Multilingual")}
                            else {Text(LocalizedStringKey(VoiceLanguage.names[destinationLanguage] ?? destinationLanguage))}
                        }
                        Button("Send recording to Carry"){
                            reviewed=draft;reviewedLanguage=destinationLanguage;confirm="submit"
                        }.disabled(waiting || engine.occupied || access.seconds==0 || draft.problem(desk.book) != nil)
                    } else {
                        Text("Connected speech does not support this language. Choose a supported language or keep this recording on your device.")
                    }
                }
            } else if clip != nil {Text("Connected speech is unavailable. Use the recording, type, or try on-device transcription.").font(.footnote)}
        } header:{Text("Connected speech")} footer:{
            if draft?.submission != nil || info != nil {Text("Withdrawing stops pending processing and deletes Carry’s service copy. It cannot recall audio already processed. Separate local drafts and review history remain.")}
        }
        .confirmationDialog(title,isPresented:Binding(get:{!confirm.isEmpty},set:{if !$0 {confirm=""}}),titleVisibility:.visible,presenting:confirm){kind in
            if kind=="withdraw" {Button("Withdraw and remove",role:.destructive){act(kind)}}
            else {Button("Confirm"){act(kind)}}
        } message:{_ in Text(description)}
        .onChange(of:listed?.version){before,after in
            if before != nil,after==nil || (after ?? 0)>(fetched?.info.version ?? 0) {fetched=nil;remote=nil}
        }
    }
    @ViewBuilder private func details(_ t:VoiceTurn)->some View {
        Text(t.prompt).font(.headline)
        if let issue=t.issue {Text(issue)}
        Button("Play service original"){play(at:0)}.disabled(waiting || engine.occupied)
        if engine.playing {Button("Stop audio"){engine.stop()}}
        ForEach(Array(t.transcripts.enumerated().reversed()),id:\.offset){i,line in
            VoiceTranscript(line:line,index:i,play:play,choose:i==t.transcripts.count-1 && draft?.canEdit != false ? {use(t)}:nil)
        }
        if let draft,draft.canEdit,!draft.words.isEmpty,draft.words.utf16.count<=6000,
           draft.words != t.transcripts.last?.text,["failed","uncertain","ready"].contains(t.info.state) {
            Button("Save correction to workspace"){confirm="correct"}.disabled(waiting || t.info.processing)
        }
        if let access {
            if t.info.state=="queued" {
                Text("Deepgram · about "+access.estimate(seconds:duration)+" for \(duration) seconds · \(access.seconds) remaining today.").font(.footnote)
                Button("Transcribe with Deepgram"){confirm="listen"}.disabled(waiting || engine.occupied || duration>access.seconds)
            }
            if t.info.played==true {Button("Play spoken response"){play(at:0,original:false)}.disabled(waiting || engine.occupied)}
            if t.info.state=="ready",t.info.language=="en",!t.info.processing {
                spoken(t,access,"question",t.prompt,edition:0)
                if let answer=t.transcripts.last {spoken(t,access,"answer",answer.text,edition:t.transcripts.count)}
            }
        }
        if !t.steps.isEmpty {
            DisclosureGroup("Processing receipts") {
                ForEach(t.steps){s in
                    Text((s.kind=="listen" ? "Transcription":"Playback")+" · "+s.state)
                    Text(s.at.asDate.formatted()).font(.footnote)
                    if let cost=s.estimatedMicros {Text("Estimate "+String(format:"$%.6f",Double(cost)/1_000_000)).font(.footnote)}
                    if let finished=s.finished {Text(String(format:"%.2f s",Double(finished-s.at)/1000)).font(.footnote)}
                    if let reason=s.reason {Text(reason)}
                }
            }
        }
    }
    @ViewBuilder private func spoken(_ t:VoiceTurn,_ access:SpeechAccess,_ part:String,_ text:String,edition:Int)->some View {
        let count=text.utf16.count
        if count<=2000,!t.steps.contains(where:{$0.kind=="speak" && $0.part==part && $0.edition==edition}) {
            Button("Generate spoken "+part+" · ≈ "+access.estimate(characters:count)){confirm=part}
                .disabled(waiting || engine.occupied || count>access.characters)
        }
    }
    private var title:String {
        switch confirm {
        case "listen":return "Send this recording to Deepgram?"
        case "answer","question":return "Send the "+confirm+" text to Deepgram?"
        case "withdraw":return "Delete the connected recording and transcript?"
        case "correct":return "Send the words in your answer as a correction?"
        default:return "Allow this recording to leave your device?"
        }
    }
    private var description:String {
        switch confirm {
        case "listen":return "One transcription. Estimated cost "+(access?.estimate(seconds:duration) ?? "unavailable")+"."
        case "answer","question":
            let count=(confirm=="answer" ? latest?.transcripts.last?.text:latest?.prompt)?.utf16.count ?? 0
            return "One buffered playback will replace any earlier playback. Estimated cost "+(access?.estimate(characters:count) ?? "unavailable")+"."
        case "withdraw":return "Pending work will stop. Processing already underway may still be billed."
        case "correct":return "This preserves earlier transcript versions and invalidates reviews that relied on them."
        default:return "Carry will store the clip for \(draft?.submission?.days ?? days) day(s). Sending this copy does not start transcription."
        }
    }
    private func use(_ t:VoiceTurn) {
        guard let line=t.transcripts.last,let account=desk.account,let note=desk.book.note(t.info.note),t.info.revision==note.revision else {return}
        if draft==nil {
            guard var item=ShortItem(account:account,note:note,block:t.info.block,format:.explanation,prompt:t.prompt,seconds:60,question:t.target["thread"]?.object) else {return}
            item.id=t.info.id
            guard let prepared=try? VoiceDraft(item,in:desk.book),t.matches(prepared),desk.startVoice(item) else {desk.message="Check the latest passage before using this version.";return}
        }
        desk.editVoice(t.info.id){v in
            guard t.matches(v),v.canEdit else {throw CarryIssue.unconfirmed}
            v.remoteEdition=t.transcripts.count;v.turn.response=line.text
        }
    }
    private func play(at:Double) {play(at:at,original:true)}
    private func play(at:Double,original:Bool) {
        guard !waiting,!engine.occupied else {return}
        request(["kind":.string("read"),"include":.string(original ? "recording":"playback")],play:at)
    }
    private func act(_ choice:String) {
        if choice=="withdraw" {
            engine.stop()
            request(["kind":.string("withdraw"),"operation":.string(newID())]);return
        }
        guard !waiting,!engine.occupied else {return}
        if choice=="submit" || choice=="retry" {
            do {
                guard var copy=draft,copy==reviewed,desk.session?.owner==copy.item.owner,!desk.locked,
                      desk.session?.expired==false,!copy.archived,copy.canEdit,
                      (choice=="retry")==(copy.submission != nil),let clip else {
                    notice=String(localized:"The answer changed. Review the recordings again.")
                    return
                }
                reviewed=nil
                let bytes=try Data(contentsOf:clip)
                if copy.submission==nil {
                    guard let reviewedLanguage,reviewedLanguage==destinationLanguage else {
                        notice=String(localized:"The language changed. Review it before sending.")
                        return
                    }
                    copy.submission=VoiceSubmit(operation:newID(),language:reviewedLanguage,sha256:VoiceDraft.digest(bytes),days:days)
                }
                let call=try copy.upload(bytes,in:desk.book)
                guard desk.editVoice(id,{$0.submission=copy.submission}) else {return}
                request(call.command)
            } catch {notice="Check the original clip and its destination. Keep it under 8 MB."}
            return
        }
        guard let latest else {notice="Check the receipt again.";return}
        var body:SectionBlock=["operation":.string(newID()),"version":.int(latest.info.version)]
        switch choice {
        case "listen":body["kind"] = .string("listen");body["consent"] = .bool(true)
        case "correct":body["kind"] = .string("correct");body["text"] = .string(draft?.words ?? "")
        case "answer","question":body["kind"] = .string("speak");body["part"] = .string(choice);body["consent"] = .bool(true)
        default:return
        }
        request(body)
    }
    private func request(_ command:SectionBlock,play:Double?=nil) {
        let token=UUID(),owner=desk.book.owner
        sent=token;notice=""
        active=command.kind=="withdraw" ? "Withdrawing":command.kind=="listen" ? "Transcribing":command.kind=="speak" ? "Generating speech":"Checking workspace"
        Task {
            let response=await desk.voicePost(VoiceCall(owner:owner,space:space,turn:id,command:command))
            guard sent==token,desk.book.owner==owner,!desk.locked else {return}
            active=""
            guard let response else {notice="Couldn’t confirm this request. Check its receipt before trying again.";return}
            if response.deleted==true {
                fetched=nil;remote=nil;engine.stop()
                if draft != nil {desk.editVoice(id){$0.submission=nil;$0.remoteEdition=nil;$0.archived=true}}
                notice="Service copy removed. To send a new version, prepare a new answer."
                return
            }
            fetched=response.turn;remote=response.turn
            if command.kind=="correct",let t=response.turn {use(t)}
            if let play,desk.panel == .voice,desk.voiceSelection==id,!engine.occupied,
               let data=try? response.verifiedAudio(command["include"]?.string=="recording") {engine.play(data,at:play)}
        }
    }
}
