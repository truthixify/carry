import SwiftUI

struct LecturePlayback:View {
    @Bindable var desk:Desk
    let engine:AnswerAudio
    let v:LectureValue
    let local:URL?
    let space:String
    @State private var loading=false
    @Environment(\.scenePhase) private var phase
    @State private var token=UUID()
    var body:some View {
        Group {
            if loading {ProgressView("Checking the audio…")}
            if engine.playing {Button("Stop playback"){engine.stop()}}
            else if local != nil || v.audio != nil {
                if let local {
                    Button("Play this device’s clip",systemImage:"play.fill"){
                        guard let data=try? Data(contentsOf:local) else {desk.message="Recording unavailable on this device.";return}
                        engine.play(data,at:v.start,until:v.end)
                    }
                }
                if let sound=v.audio {
                    Button("Play project recording",systemImage:"play.circle"){Task {await play(sound)}}.disabled(loading)
                }
            } else if v.recordedHere==true {Text("The recording was kept on another device or removed. Your marker is still available.")}
            else {Label("No recording",systemImage:"mic.slash").font(.callout).foregroundStyle(.secondary)}
        }
        .onChange(of:phase){_,next in if next != .active {token=UUID();loading=false;engine.stop()}}
        .onDisappear {token=UUID();engine.stop()}
    }
    private func play(_ sound:LectureValue.Audio) async {
        let ticket=UUID(),selection=desk.lectureSelection
        token=ticket;loading=true
        if let files=desk.packFiles,
           let pack=desk.book.offlinePacks.first(where:{pack in
               pack.space==space && desk.packState(pack) == .ready && pack.entries.contains(where:{$0.meta.file==sound.file && $0.meta.revision==sound.revision})
           }),let item=pack.entries.first(where:{$0.meta.file==sound.file && $0.meta.revision==sound.revision}) {
            let bytes=await Task.detached(priority:.userInitiated){try? files.read(item)}.value
            guard ticket==token else {return}
            loading=false
            guard let bytes,phase == .active,desk.lectureSelection==selection,desk.panel == .lecture,!engine.occupied,
                  let current=desk.book.pack(pack.id),desk.packState(current) == .ready,current.entries.contains(item),
                  item.accessible(in:desk.book,now:Date()) else {desk.message="Check the saved recording in Last Bar.";return}
            engine.play(bytes,at:v.start,until:v.end)
            return
        }
        guard !desk.offline else {loading=false;desk.message="Prepare this recording in Last Bar when connected.";return}
        let audio=await desk.readFile(space,sound.file,sound.revision,include:"original")
        guard ticket==token else {return}
        loading=false
        guard phase == .active,desk.lectureSelection==selection,desk.panel == .lecture,!engine.occupied,
              let meta=desk.account?.library?.files?.first(where:{$0.file==sound.file && $0.revision==sound.revision && $0.space==space}),
              meta.digest==audio?.meta.digest,let original=audio?.original else {desk.message="Recording unavailable. Check the original file.";return}
        engine.play(original,at:v.start,until:v.end)
    }
}
struct LectureInk:View {
    let sheet:InkPage
    let region:LectureValue.Region
    var choose:((LectureValue.Region)->Void)?
    @State private var start:CGPoint?
    @State private var current:CGPoint?
    var body:some View {
        if let image=UIImage(data:sheet.preview) {
            GeometryReader {geo in
                let s=geo.size
                let saved=CGRect(x:s.width*CGFloat(region.x)/1000,y:s.height*CGFloat(region.y)/1000,
                                 width:s.width*CGFloat(region.width)/1000,height:s.height*CGFloat(region.height)/1000)
                let selection=outline(s) ?? saved
                Image(uiImage:image).resizable().scaledToFit()
                    .overlay(alignment:.topLeading){
                        Rectangle().fill(Color.accentColor.opacity(0.1)).stroke(Color.accentColor,lineWidth:2)
                            .frame(width:selection.width,height:selection.height)
                            .offset(x:selection.minX,y:selection.minY)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:4).onChanged{g in
                        if choose != nil {start=g.startLocation;current=g.location}
                    }.onEnded{_ in
                        defer {start=nil;current=nil}
                        guard let choose,let r=outline(s),r.width>5,r.height>5 else {return}
                        let x=Int(1000*r.minX/s.width),y=Int(1000*r.minY/s.height)
                        choose(.init(page:sheet.id,stamp:sheet.stamp,x:x,y:y,width:min(1000-x,Int(1000*r.width/s.width)),
                                     height:min(1000-y,Int(1000*r.height/s.height))))
                    },including:choose==nil ? .none:.all)
            }.aspectRatio(0.75,contentMode:.fit).frame(maxWidth:370)
            .accessibilityLabel(sheet.title+" · marked region")
            if let choose {
                Button("Use full page"){choose(.init(page:sheet.id,stamp:sheet.stamp,x:0,y:0,width:1000,height:1000))}
            }
        }
    }
    private func outline(_ size:CGSize)->CGRect? {
        guard let a=start,let b=current else {return nil}
        return CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
            .intersection(CGRect(origin:.zero,size:size))
    }
}

struct MarkerReader:View {
    @Bindable var desk:Desk
    let item:LectureMarker
    let engine:AnswerAudio
    @State private var response=""
    @State private var showKey=false
    @State private var removal=""
    private var v:LectureValue {item.value}
    private var waiting:Bool {desk.book.waitingLesson(item.id) != nil}
    private var current:Bool {item.current(in:desk.book)}
    var body:some View {
        Section {
            Text(v.title).font(.title3.weight(.medium))
            if !v.question.isEmpty {Text(v.question)}
            if !item.original.isEmpty,item.original != v.question {Text("First question · "+item.original).font(.callout)}
            if let detail=item.problem {Text(detail)}
            if item.state != "trash" {
                Button("Edit marker"){desk.reviseMoment(item)}.disabled(waiting)
                if item.undo {Button("Undo marker edit"){desk.postMoment(item,"undo")}.disabled(waiting)}
            }
        } header:{Text(item.label+" · "+v.timestamp)}
        if item.state != "trash" {
            source
            if current,let lesson=item.lesson {explanation(lesson)}
            if !item.attempts.isEmpty {attempts}
            if current {
                Button(item.lesson==nil ? "Explain this step":"Request a fresh check"){desk.postMoment(item,"explain")}.disabled(waiting)
                merge
            }
        }
        Section {
            if item.state != "trash" {
                Button("Move marker to Trash",role:.destructive){removal="trash"}.disabled(waiting)
            } else {
                Button("Restore marker"){desk.postMoment(item,"restore")}.disabled(waiting)
                Button("Delete marker permanently",role:.destructive){removal="erase"}.disabled(waiting)
            }
        }
        .confirmationDialog(removal=="erase" ? "Delete this marker and its attempts permanently?":"Move this marker to Trash?",
            isPresented:Binding(get:{!removal.isEmpty},set:{if !$0 {removal=""}}),presenting:removal){kind in
                Button(kind=="erase" ? "Delete permanently":"Move to Trash",role:.destructive){desk.postMoment(item,kind)}
            }
    }
    private var source:some View {
        Section {
            if let n=desk.book.note(item.note) {
                if let page=v.page {Text("Page \(page)")}
                if current,let p=v.passage,let text=v.selected(n) {
                    DisclosureGroup("Selected passage") {
                        Text(text).textSelection(.enabled)
                        Button("Open in note"){desk.openSection(note:n.id,revision:n.revision,block:p.block,start:p.start,end:p.end)}
                    }
                }
                if let ink=v.ink,let sheet=desk.book.linkableSheets(note:n.id,space:item.space).first(where:ink.current) {
                    LectureInk(sheet:sheet,region:ink)
                    Button("Open handwritten page") {
                        desk.openHandwriting(ink,note:n.id,space:item.space)
                    }
                } else if v.ink != nil {
                    Label("Original writing changed or removed",systemImage:"exclamationmark.triangle")
                }
                if current,let slide=v.slide {
                    let spot=SourceSpot(file:slide.file,revision:slide.revision,part:slide.part,start:0,end:1)
                    NavigationLink("Follow linked slide · version "+slide.revision){PassageScreen(desk:desk,space:n.space,source:spot)}
                }
            }
            if current || v.audio==nil {
                let local=desk.lectureInbox.shortRecording(desk.book.school.recordings[item.id])
                LecturePlayback(desk:desk,engine:engine,v:v,local:local,space:item.space)
            }
            if let text=v.transcript,current {
                DisclosureGroup("Confirmed transcript") {
                    Text(text)
                    ForEach(Array((item.transcripts ?? []).dropLast().enumerated()),id:\.offset){_,old in
                        Text(old.at.asDate.formatted()+" · "+String(format:"%02d:%02d.%01d",old.time/60000,(old.time/1000)%60,(old.time/100)%10))
                            .font(.caption.monospacedDigit())
                        Text(old.text).font(.footnote)
                    }
                }
            }
        } header:{Text("Lecture material")}
    }
    @ViewBuilder private func explanation(_ lesson:Explanation)->some View {
        Section("From the "+lesson.source.kind) {
            Text(lesson.source.text).font(.system(.body,design:.serif)).textSelection(.enabled)
            Text(lesson.source.location).font(.footnote).foregroundStyle(.secondary)
        }
        Section {
            Text(lesson.concept).font(.headline)
            Text(lesson.explanation)
            Text("Worked example").font(.headline)
            Text(lesson.example)
            DisclosureGroup("Likely prerequisite",isExpanded:$showKey) {
                Text(lesson.prerequisite)
                if let earlier=lesson.prior {
                    Text(earlier.text).font(.callout)
                    Button("Open the preceding paragraph"){desk.openSection(note:item.note,revision:v.revision,block:earlier.block)}
                }
            }
        } header:{Text("Carry’s interpretation")} footer:{Text("The example is for practice. Numbers in the example are separate from the lecture.")}
        Section("Quick check") {
            Text(lesson.prompt)
            TextField("Your answer",text:$response,axis:.vertical)
            Button("Check answer") {
                desk.postMoment(item,"answer",["edition":.int(lesson.edition),"answer":.string(response)])
            }.disabled(response.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || response.utf16.count>1000 || waiting)
            if let last=item.attempts.last,last.edition==lesson.edition {
                Text(last.feedback)
                if last.outcome != "correct" {
                    Button("Review the prerequisite"){showKey=true}
                    DisclosureGroup("Compare expected answer"){Text(lesson.expected)}
                }
            }
            if let linked=desk.book.matchingPractice(item) {
                Button("Open in practice"){desk.showPractice(card:linked.id)}
            } else if let queued=desk.book.school.pending.first(where:{$0.call.command["source"]?.object["marker"]?.string==item.id}) {
                Button("Review queued practice"){desk.showPractice(card:queued.target,space:item.space)}
            } else if let note=desk.book.note(item.note) {
                Button(item.practiceSource["mistake"]==nil ? "Add to practice":"Practice this mistake") {
                    desk.makePractice(note,source:item.practiceSource,style:"check",difficulty:"standard")
                }.disabled(waiting)
            }
        }
        .onChange(of:item.attempts.count){_,_ in response="";showKey=item.attempts.last?.outcome != "correct"}
    }
    private var attempts:some View {
        DisclosureGroup("Earlier attempts · \(item.attempts.count)") {
            ForEach(item.attempts.reversed()){a in
                Text(a.answer)
                Text(a.outcome.capitalized+" · check \(a.edition) · "+a.at.asDate.formatted()).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private var merge:some View {
        let choices=desk.book.markers.filter{$0.id != item.id && $0.note==item.note && $0.current(in:desk.book) && desk.book.waitingLesson($0.id)==nil}
        if !choices.isEmpty {
            DisclosureGroup("Combine questions") {
                Text("Keep this time and its links. Move the other marker to Trash. Undo restores the two markers.").font(.footnote)
                ForEach(choices){other in
                    Button(other.value.timestamp+" · "+other.value.title){
                        desk.postMoment(item,"merge",["other":.string(other.id),"otherVersion":.int(other.version)])
                    }.disabled(waiting)
                }
            }
        }
    }
}
