import SwiftUI

struct ScanReview:View {
    @Bindable var desk:Desk
    let space,id:String
    @State private var original:UIImage?
    @State private var fetching=false
    @State private var enlarging=false
    @State private var newText=""
    @State private var due:String?
    @State private var picked:Int?
    @State private var action:PaperDecision?
    private struct PaperDecision:Identifiable {
        let id=newID()
        let version:Int
        let title,detail:String
        let fields:SectionBlock
    }
    private var scan:PaperScan? {
        guard !desk.locked,desk.book.paperAvailable(space) else {return nil}
        return desk.book.paperShelf.scans.first{$0.id==id && $0.space==space}
    }
    private var waiting:PaperPost? {desk.book.paperQueue.first{$0.target==id}}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if let scan {
                source(scan)
                if let pending=waiting {
                    Text(pending.problem ?? "Waiting to sync your decision. This is the last accepted version.")
                    Button("Check Sync"){desk.panel = .sync}
                }
                if let page=desk.book.paperShelf.pages.first(where:{$0.id==scan.page && $0.space==space}) {
                    Section {
                        ForEach(scan.rows){row in
                            if page.rows.indices.contains(row.index) {line(page.rows[row.index],row,scan)}
                        }
                    } header:{Text(page.title+" · "+page.code)}
                    footer:{Text("A later photo can add new ticks. Earlier completions are kept until you decide to undo one.")}
                }
                additions(scan)
                Section("History") {
                    ForEach(scan.history.reversed()){change in
                        VStack(alignment:.leading){
                            Text(change.label+(change.index.map{" · row \($0+1)"} ?? ""))
                            Text(change.at.asDate.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let page=scan.page {
                    let related=desk.book.paperShelf.scans.filter{$0.space==space && $0.page==page && $0.id != id}
                    if !related.isEmpty {
                        Section("Other photos of this page"){
                            ForEach(related){prior in
                                NavigationLink(prior.at.asDate.formatted()+" · \(prior.completed) completed"){
                                    ScanReview(desk:desk,space:space,id:prior.id)
                                }
                            }
                        }
                    }
                }
                NavigationLink("Prepare the next sheet"){PaperPlan(desk:desk,space:space,after:scan.id)}
            } else {Text("This comparison is unavailable. Check the project and your access.")}
        }
        .navigationTitle("Paper comparison").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(action?.title ?? "Apply this change?",isPresented:Binding(get:{action != nil},set:{if !$0 {action=nil}}),
                            titleVisibility:.visible,presenting:action){decision in
            Button("Confirm change"){accept(decision)}
            Button("Cancel",role:.cancel){}
        }message:{decision in Text(decision.detail)}
        .onChange(of:scan?.digest) {_,_ in
            original=nil;enlarging=false;action=nil;newText="";picked=nil;due=nil
        }
        .sheet(isPresented:$enlarging) {
            if scan != nil,let original {
                NavigationStack {
                    ScrollView([.horizontal,.vertical]){Image(uiImage:original).accessibilityLabel("Full original page")}
                        .navigationTitle("Original page").navigationBarTitleDisplayMode(.inline)
                        .toolbar {Button("Close"){enlarging=false}}
                }
            }
        }
    }
    private func source(_ s:PaperScan)->some View {
        Section {
            if let original {
                Image(uiImage:original).resizable().scaledToFit().frame(maxHeight:350)
                    .accessibilityLabel("Original photo from "+s.at.asDate.formatted())
                Button("Inspect at full size"){enlarging=true}
            } else if fetching {ProgressView("Checking the photo…")}
            else {
                Button("Open original photo",systemImage:"photo"){
                    fetching=true
                    Task {
                        defer {fetching=false}
                        guard let source=await desk.readFile(space,s.file,s.revision,include:"original"),
                              scan?.digest==s.digest,let data=source.original,data.sha256==s.digest,
                              let image=UIImage(data:data) else {
                            desk.message="Reconnect or check the original photo in Files.";return
                        }
                        original=image
                    }
                }
            }
        } header:{Text(s.mapping=="notebook" ? "Notebook page":"Original sheet")}
        footer:{Text("Photo v"+s.revision+" · Compared "+s.at.asDate.formatted()+" · Review v\(s.version)")}
    }
    private func line(_ printed:PrintRow,_ r:PaperScan.Row,_ s:PaperScan)->some View {
        let current=desk.account?.spaces.first(where:{$0.id==space})?.details.tasks.first{$0.id==printed.task}
        return VStack(alignment:.leading,spacing:7){
            Text("\(r.index+1). "+printed.title).font(.headline)
            Text("At print · open, v\(printed.revision) · "+r.seen+" · \(r.confidence/10)% confidence").font(.caption)
            Text(r.reason)
            if let current {
                Text("Now · "+current.title+" · "+(current.done ? "Complete":"Open")).foregroundStyle(.secondary)
                if r.outdated==true {
                    Text("This task changed after the last comparison.").font(.callout)
                    if r.canReview {
                        Button("Compare again"){
                            desk.submitPaper(space,["kind":.string("recheck"),"scan":.string(id),
                                                     "version":.int(s.version),"index":.int(r.index)])
                        }.buttonStyle(.borderless)
                    }
                } else if r.state=="completed" && current.done {
                    Button("Undo this completion"){
                        propose(s,"undo",row:r,title:"Reopen one task?",detail:current.title)
                    }.buttonStyle(.borderless)
                } else if r.canReview,!current.done,let revision=r.current,let schedule=r.schedule,
                          current.title==r.title && current.note==printed.note {
                    Button("Confirm this task was completed"){
                        propose(s,"resolve",row:r,title:"Complete this task?",detail:current.title,extras:[
                            "current":.int(revision),"schedule":.int(schedule),"title":.string(current.title),"choice":.string("complete")])
                    }.buttonStyle(.borderless)
                }
                if r.state=="review" {
                    Button("Leave unchanged"){
                        propose(s,"resolve",row:r,title:"Leave the task unchanged?",detail:current.title,extras:["choice":.string("ignore")])
                    }.buttonStyle(.borderless)
                }
            } else {Text("Not in the current list. The original mark is preserved.")}
        }.padding(.vertical,5).disabled(waiting != nil)
    }
    @ViewBuilder private func additions(_ s:PaperScan)->some View {
        Section {
            ForEach(s.added){a in Label(a.title,systemImage:"checkmark.circle")}
            ForEach(s.suggestions.indices,id:\.self){i in
                if !s.added.contains(where:{$0.suggestion==i}) {
                    Button(s.suggestions[i]){picked=i;newText=s.suggestions[i]}
                }
            }
            if picked != nil {Button("Clear suggestion"){picked=nil;newText=""}}
            TextField("Describe one new task",text:$newText,axis:.vertical).lineLimit(1...4)
            DueField(value:$due)
            Button("Review new task",systemImage:"plus"){
                var more:SectionBlock=["task":.string(newID()),"title":.string(newText)]
                if let picked {more["suggestion"] = .int(picked)}
                if let due {more["due"] = .string(due)}
                propose(s,"add",title:"Add one task to this project?",detail:newText+(due.map{" · Due "+$0} ?? ""),extras:more)
            }.disabled(newText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || newText.utf16.count>240)
        } header:{Text("Handwritten additions")} footer:{
            Text("Choose a suggestion or type a task from the photo. Check the wording before adding it.")
        }.disabled(waiting != nil)
    }
    private func propose(_ scan:PaperScan,_ kind:String,row:PaperScan.Row?=nil,title:String,detail:String,extras:SectionBlock=[:]){
        var v:SectionBlock=["kind":.string(kind),"scan":.string(id),"version":.int(scan.version)]
        v.merge(extras){a,_ in a}
        if let row {v["index"] = .int(row.index)}
        action=PaperDecision(version:scan.version,title:title,detail:detail,fields:v)
    }
    private func accept(_ decision:PaperDecision){
        guard scan?.version==decision.version,waiting==nil else {desk.message="This page changed. Check it again.";return}
        if desk.submitPaper(space,decision.fields) != nil,decision.fields.kind=="add" {picked=nil;due=nil;newText=""}
    }
}
