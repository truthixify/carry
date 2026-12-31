import SwiftUI
import AVFAudio

struct LectureView:View {
    @Bindable var desk:Desk
    @Environment(\.scenePhase) private var phase
    @State private var engine=AnswerAudio()
    @State private var recording:String?
    @State private var consent=false
    @State private var remove:URL?
    @State private var stray:[URL]=[]
    private var mic:VoiceCapture {engine.mic}
    private var notes:[Note] {
        (desk.account?.notes ?? []).filter{n in desk.book.draft(n.id)==nil && desk.account?.spaces.contains(where:{$0.id==n.space})==true}
    }
    private var active:Note? {
        if let id=desk.lectureNote {return notes.first{$0.id==id}}
        return notes.first
    }
    private var capturing:Bool {mic.recording || mic.paused || mic.waiting}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if !engine.notice.isEmpty {Text(engine.notice).font(.callout)}
            if let id=desk.lectureSelection {
                Button("All markers",systemImage:"chevron.left"){
                    engine.stop();desk.lectureSelection=nil
                }
                if let pending=desk.book.waitingLesson(id) {LessonWaiting(desk:desk,pending:pending)}
                if let local=desk.book.localMoment(id),let n=desk.book.note(local.note),n.space==local.space {
                    MarkerEditor(desk:desk,draft:local,note:n,engine:engine)
                        .disabled(desk.book.waitingLesson(id) != nil).id(id)
                } else if let marker=desk.book.marker(id) {
                    MarkerReader(desk:desk,item:marker,engine:engine).id(id)
                } else {Text("The lecture or marker is unavailable. Check the current project.")}
            } else {
                if let note=active {capture(note)}
                else if notes.isEmpty {Text("Save a lecture note in your workspace to start. You can mark a page or a passage without recording.")}
                if !notes.isEmpty,!capturing {selector}
                sections
                if !capturing {KeptWork(desk:desk,action:"lecture",target:nil)}
            }
        }
        .onAppear{reload()}
        .onChange(of:desk.lectureSelection){_,next in engine.stop();if next==nil {reload()}}
        .onChange(of:phase){_,p in if p != .active {end("Recording or playback stopped when Carry left the foreground.")}}
        .onChange(of:desk.session){_,_ in engine.stop();stray=[];recording=nil;remove=nil}
        .onChange(of:desk.locked){_,locked in if locked {end("Session ended.")}}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){_ in end("Audio was interrupted.")}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)){n in
            guard let raw=n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason=AVAudioSession.RouteChangeReason(rawValue:raw),
                  [.oldDeviceUnavailable,.newDeviceAvailable,.override,.noSuitableRouteForCategory].contains(reason) else {return}
            end("Audio output changed.")
        }
        .onDisappear {engine.stop()}
        .confirmationDialog("Delete this recording on this device?",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}}),presenting:remove){url in
            Button("Delete local recording",role:.destructive){delete(url)}
        } message:{_ in Text("Your questions and workspace copies remain. Markers without another recording will become silent.")}
    }
    private var selector:some View {
        Picker("Lecture",selection:Binding(get:{active?.id ?? ""},set:{id in
            desk.lectureNote=id;recording=nil;consent=false;engine.stop()
        })){
            if active==nil {Text("Choose a saved note").tag("")}
            ForEach(notes){v in
                Text((desk.account?.spaces.first(where:{$0.id==v.space})?.title ?? "")+" · "+v.title.noteTitle).tag(v.id)
            }
        }
    }
    private func capture(_ note:Note)->some View {
        Section {
            Button {
                var selected:String?
                let clip=capturing ? recording:nil
                let ok=desk.changeBook{b in selected=try b.markMoment(note:note.id,at:capturing ? mic.elapsed:0,clip:clip)}
                if ok,!capturing {desk.lectureSelection=selected}
            } label:{
                Label(capturing ? "Lost Here · "+mic.duration:"Mark this moment",systemImage:"bookmark.fill")
                    .font(.headline).frame(maxWidth:.infinity).monospacedDigit()
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(mic.waiting || mic.paused || (mic.recording && recording==nil))
            if capturing {
                Label(mic.waiting ? "Waiting for permission":mic.paused ? "Paused":"Recording on this device",systemImage:"mic.circle.fill")
                if mic.recording {Button("Pause"){mic.pause()}}
                if mic.paused {Button("Resume"){mic.resume()}}
                Button("Stop recording",role:.destructive){end("Stopped. Your clip and markers are saved here.")}
            } else {
                DisclosureGroup("Optional recording") {
                    Text("Obtain permission from the people speaking. Record up to ten minutes per clip. Sending audio to the project is separate.").font(.footnote)
                    Toggle("I have permission to record",isOn:$consent)
                    Button("Start recording here",systemImage:"mic"){Task {await begin(note)}}.disabled(!consent)
                }
            }
            if !mic.reason.isEmpty {Text(mic.reason)}
        } header:{Text(note.title.noteTitle)} footer:{
            Text(capturing ? "Tap Lost Here each time you need a bookmark. Add questions when you stop.":"No recording required. Mark a slide, select text or outline a handwritten region.")
        }
    }
    @ViewBuilder private var sections:some View {
        let local=desk.book.school.local.filter{desk.book.note($0.note)?.space==$0.space}
        let saved=desk.book.markers.filter{desk.book.localMoment($0.id)==nil}
        if !local.isEmpty {
            Section("On this device") {
                ForEach(local){m in link(m.id,m.note,m.value,desk.book.waitingLesson(m.id)==nil ? "Draft":"Waiting to sync")}
            }.disabled(capturing)
        }
        if saved.contains(where:{$0.state != "trash"}) {
            Section("In your workspace"){
                ForEach(saved.filter{$0.state != "trash"}.sorted{$0.updated>$1.updated}){v in link(v.id,v.note,v.value,v.label)}
            }.disabled(capturing)
        }
        if saved.contains(where:{$0.state=="trash"}) {
            DisclosureGroup("Marker Trash"){
                ForEach(saved.filter{$0.state=="trash"}){v in link(v.id,v.note,v.value,v.label)}
            }.disabled(capturing)
        }
        if !capturing {
            let recordings=desk.book.school.clips.filter{desk.lectureInbox.shortRecording($0.id) != nil && desk.book.note($0.note)?.space==$0.space}
            if !recordings.isEmpty || !stray.isEmpty {
                DisclosureGroup("Recordings on this device") {
                    ForEach(recordings){v in
                        if let url=desk.lectureInbox.shortRecording(v.id) {
                            Text((desk.book.note(v.note)?.title.noteTitle ?? "Lecture")+" · "+v.at.formatted())
                            ListenToClip(url:url)
                            Button("Remove recording",role:.destructive){remove=url}
                        }
                    }
                    ForEach(stray,id:\.self){url in
                        Text("Recovered clip")
                        ListenToClip(url:url)
                        Button("Remove recording",role:.destructive){remove=url}
                    }
                }
            }
        }
    }
    private func link(_ id:String,_ note:String,_ value:LectureValue,_ status:String)->some View {
        Button {desk.lectureNote=note;desk.lectureSelection=id} label:{
            VStack(alignment:.leading,spacing:4){
                Text(value.timestamp+" · "+value.title).font(.headline.monospacedDigit())
                if !value.question.isEmpty {Text(value.question).lineLimit(2)}
                Text((desk.book.note(note)?.title.noteTitle ?? "Lecture")+" · "+status).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private func begin(_ note:Note) async {
        let inbox=desk.lectureInbox
        guard consent,!capturing else {return}
        consent=false;engine.stop();mic.clear();recording=nil
        await mic.begin(in:inbox)
        guard mic.recording,let url=mic.location,inbox.owns(url),desk.lectureInbox.folder==inbox.folder,
              desk.panel == .lecture,desk.lectureSelection==nil,active?.id==note.id else {mic.stop();return}
        let key=url.deletingPathExtension().lastPathComponent
        guard desk.changeBook({$0.school.clips.insert(LectureClip(id:key,note:note.id,space:note.space),at:0)}) else {mic.stop();return}
        recording=key
    }
    private func end(_ detail:String) {
        guard engine.occupied else {return}
        engine.stop(detail);consent=false;reload()
    }
    private func reload(){
        stray=(try? desk.recoveredLectureClips()) ?? []
    }
    private func delete(_ url:URL) {
        guard desk.lectureInbox.owns(url),!capturing else {return}
        do {try desk.removeLectureRecording(url)}
        catch {desk.message=String(localized:"The recording could not be removed. Check other open windows and device storage.")}
        reload()
    }
}

struct LessonWaiting:View {
    @Bindable var desk:Desk
    let pending:LessonPost
    var body:some View {
        Section {
            Label(pending.problem ?? "Saved here · waiting for the service",systemImage:"arrow.triangle.2.circlepath")
            LessonChoice(post:pending)
            if let answer=pending.call.command["answer"]?.string {Text(answer).textSelection(.enabled)}
            Button("Retry on this device"){desk.retryLesson(pending)}.disabled(desk.busy)
            if pending.problem != nil {
                Button(pending.call.command.kind=="save" ? "Return to draft":"Keep a copy here and review"){
                    desk.changeBook{try $0.setLessonAside(pending)}
                }
            }
        } footer:{Text("A retry uses the original submission. Later edits stay separate.")}
    }
}
