import SwiftUI

struct CheckedPhrase:View {
    let value:Phrase
    var body:some View {
        (Text(value.before)+Text(value.match).bold().foregroundColor(.pine)+Text(value.after))
            .font(.system(.body,design:.serif)).textSelection(.enabled)
    }
}

struct WorkspaceSearch:View {
    @Bindable var desk:Desk
    let account:Account
    @Environment(\.scenePhase) private var phase
    @State private var query=""
    @State private var kind="all"
    @State private var scope="active"
    @State private var space=""
    @State private var after=false
    @State private var before=false
    @State private var first=Date()
    @State private var last=Date()
    @State private var skip=0
    @State private var retry=0
    @State private var output:SearchResults?
    @State private var checked:Key?
    struct Key:Equatable {let cursor:String;let input:FindCall;let active:Bool;let retry:Int}
    private var key:Key {
        let cal=desk.book.region.calendar
        let start=Int64(cal.startOfDay(for:first).timeIntervalSince1970*1000)
        let end=Int64((cal.date(byAdding:.day,value:1,to:cal.startOfDay(for:last)) ?? last).timeIntervalSince1970*1000)
        let input=FindCall(owner:account.owner,query:query,kind:kind,scope:scope,spaces:space.isEmpty ? nil:[space],
                           from:after ? start:nil,until:before ? end:nil,skip:skip)
        return Key(cursor:account.cursor,input:input,active:phase == .active,retry:retry)
    }
    private var filters:some View {
        Section {
            TextField("Find in workspace",text:$query).textInputAutocapitalization(.never).autocorrectionDisabled()
            Picker("Type",selection:$kind) {
                ForEach(["all","project","note","tag","task","comment","file","link","transcript"],id:\.self) {Text($0.capitalized)}
            }
            Picker("Search in",selection:$scope) {
                Text("Active").tag("active");Text("Archived").tag("archived");Text("Both").tag("both")
            }.onChange(of:scope){space=""}
            DisclosureGroup("Project and dates") {
                Picker("Project",selection:$space) {
                    Text("All included projects").tag("")
                    if scope != "archived" {
                        ForEach(account.spaces){s in Text(s.display(in:account.spaces)).tag(s.id)}
                    }
                    if scope != "active" {
                        ForEach((account.library?.closed ?? []).filter{$0.note==nil && $0.state=="archived"}) {s in
                            Text(s.title+" · "+String(s.space.prefix(6))+" · Archived").tag(s.space)
                        }
                    }
                }
                Toggle("From date",isOn:$after)
                if after {DatePicker("From",selection:$first,displayedComponents:.date)}
                Toggle("Through date",isOn:$before)
                if before {DatePicker("Through",selection:$last,displayedComponents:.date)}
            }
        } footer:{Text("Search uses saved projects only. Unfiled items stay in Quick capture.")}
    }
    var body:some View {
        Group {
            filters
            if query.utf16.count>240 {
                Text("Use up to 240 characters.")
            } else if checked != key || phase != .active { ProgressView("Checking access…") }
            else if let output {
                Section("Results") {
                    if output.hits.isEmpty {Text("No matching items in this search.")}
                    ForEach(Array(output.hits.enumerated()),id:\.offset) {_,hit in result(hit)}
                    ForEach(Array(output.notices.enumerated()),id:\.offset) {_,n in Text(n.title+" · "+n.reason).font(.callout)}
                    if skip>0 {Button("First results"){skip=0}}
                    if output.more {Button("More results"){skip+=output.hits.count}}
                }
            } else {Text("Workspace search needs a connection. Choose This device to search saved notes here.")}
            Button("Refresh results"){retry+=1}
        }
        .onChange(of:key.input){old,new in if old.skip==new.skip {skip=0}}
        .task(id:key){
            let requested=key
            output=nil;checked=nil
            guard requested.active,query.utf16.count<=240 else {return}
            do {try await Task.sleep(for:.milliseconds(240))} catch {return}
            let found=await desk.readBound(requested.input)
            guard !Task.isCancelled,requested==key else {return}
            output=found?.results;checked=requested
        }
    }
    @ViewBuilder func result(_ h:SearchHit)->some View {
        if let source=h.source {
            NavigationLink {PassageScreen(desk:desk,space:h.space,source:source)} label:{row(h)}
        } else if h.archived {
            NavigationLink {Form {ClosedList(desk:desk)}.navigationTitle("Archive & Trash")} label:{row(h)}
        } else if let file=h.file,let project=account.spaces.first(where:{$0.id==h.space}),
                  let item=account.library?.files?.first(where:{$0.space==h.space && $0.file==file}) {
            NavigationLink { SourceReader(desk:desk,space:project,file:file,initial:item.revision,digest:item.digest) } label:{row(h)}
        } else if let note=h.note {
            Button {desk.openSection(note:note,revision:h.revision,block:h.block,start:h.start,end:h.end)} label:{row(h)}
        } else {
            NavigationLink {ProjectScreen(desk:desk,id:h.space)} label:{row(h)}
        }
    }
    func row(_ h:SearchHit)->some View {
        VStack(alignment:.leading,spacing:5){
            Text(h.project+" · "+String(h.space.prefix(6))+(h.archived ? " · Archived":"")).font(.caption).foregroundStyle(.secondary)
            Text(h.title.noteTitle).font(.headline)
            Text(h.location+" · "+h.at.asDate.formatted(date:.abbreviated,time:.omitted)).font(.caption)
            if !query.isEmpty {CheckedPhrase(value:h.excerpt).lineLimit(4)}
        }.foregroundStyle(.primary)
    }
}

struct PassageCard:View {
    @Bindable var desk:Desk
    let space:String,passage:FoundPassage
    var controls=true
    var body:some View {
        let spot=passage.source
        VStack(alignment:.leading,spacing:6) {
            Text(passage.title ?? "Source unavailable").font(.headline)
            Text((passage.location ?? "Reference "+String(spot.file.prefix(6))+" · Part \(spot.part+1) · Characters \(spot.start+1)–\(spot.end)")+" · v"+spot.revision)
                .font(.caption).foregroundStyle(.secondary)
            if let excerpt=passage.excerpt {CheckedPhrase(value:excerpt)}
            Text(passage.access=="none" ? "No access":passage.access=="archive" ? "Archive access":"Project access")
                .font(.caption.bold())
            Text(passage.reason).font(.callout)
        }
        if controls {
            if passage.access=="archive" {
                NavigationLink("Archive & Trash"){Form {ClosedList(desk:desk)}}
            } else if let project=desk.account?.spaces.first(where:{$0.id==space}) {
                if passage.access=="project",let item=desk.account?.library?.files?.first(where:{$0.file==spot.file && $0.space==space}) {
                    NavigationLink("Open saved version") {
                        SourceReader(desk:desk,space:project,file:item.file,initial:spot.revision,digest:item.revision==spot.revision ? item.digest:"")
                    }
                }
                NavigationLink("Check files & connections"){Form {SourceList(desk:desk,space:project)}}
            }
        }
    }
}

struct PassageScreen:View {
    @Bindable var desk:Desk
    let space:String,source:SourceSpot
    var citeInAnswer:(()->Bool)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var result:FoundPassage?
    @State private var title=""
    @State private var note=""
    @State private var checked=""
    @State private var due:String?
    @State private var linked=false
    @State private var retry=0
    var key:String {(desk.account?.cursor ?? "")+"-"+String(retry)+(phase == .active ? "a":"i")}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if let result,checked==key,phase == .active {
                Section {PassageCard(desk:desk,space:space,passage:result)}
                if let citeInAnswer {
                    if result.state=="current",result.source==source,result.access=="project",result.excerpt != nil {
                        Section {
                            Button("Cite in answer",systemImage:"quote.opening") {
                                if citeInAnswer() {dismiss()}
                            }.disabled(desk.busy || desk.locked || desk.offline || !desk.stored)
                        } footer:{
                            Text("Prepares an edit on this device. Approval adds your answer and a citation to the note.")
                        }
                    } else {
                        Text("This passage changed or access ended. Return to your answer and choose a current source.")
                    }
                } else if result.access=="project" {
                    Section("Link to work") {
                        if !linked {
                            TextField("New task",text:$title)
                            DueField(value:$due)
                            Picker("Related note",selection:$note) {
                                Text("None").tag("")
                                ForEach((desk.account?.notes ?? []).filter{$0.space==space}) {n in Text(n.title.noteTitle).tag(n.id)}
                            }
                            Button("Link task to passage"){
                                Task {
                                    let task=ProjectTask(title:title,due:due,note:note.isEmpty ? nil:note,source:source)
                                    let change:SectionBlock=["kind":.string("task"),"task":.object(task.fields)]
                                    if await desk.organize(space,change) != nil {linked=true}
                                }
                            }.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || title.utf16.count>240 || desk.busy)
                        } else {Text("Task linked to passage.")}
                        Button("Keep for my next saved place") {
                            desk.chosenPassage=(space,source)
                            desk.panel=desk.book.current?.space==space && desk.book.local==nil ? .savePlace:nil
                        }
                    }
                }
            } else if key != checked {ProgressView("Checking source…")}
            else {Text("Unable to open the reference.")}
            Button("Refresh source"){retry+=1}
        }.navigationTitle("Source passage")
            .task(id:key) {
                let requested=key
                result=nil
                guard phase == .active else {return}
                let r=await desk.readBound(PlaceCall(action:"passage",owner:desk.account?.owner,space:space,source:source))
                guard !Task.isCancelled else {return}
                result=r?.passage;checked=requested
            }
    }
}
