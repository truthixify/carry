import SwiftUI

private enum MemorySearchTarget:Hashable {
    case feedback
    case passage(String)
}

struct ProjectMemoryView:View {
    @Bindable var desk:Desk
    var anchor:ProjectMemoryAnchor? = nil
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    // Only the locator, receipt and answer identity travel to the reader.
    // The search results still clear on disappearance, including paid searches.
    private struct Reading {
        let target:ProjectMemoryAnchor
        let citation:AnswerCitation
    }
    @State private var reading:Reading?
    @State private var cited=false
    @State private var mode="Find"
    @State private var page:MemoryPage?
    @State private var query=""
    @FocusState private var enteringQuery:Bool
    @State private var comparison=MemoryComparison()
    @State private var selected:Set<String>=[]
    @State private var days=7
    @State private var working=false
    @State private var request=UUID()
    @State private var notice=""
    @State private var confirm:MemoryCall?
    @State private var context:SessionContext?
    @State private var now=Date()
    private var active:Bool {
        guard !desk.locked else {return false}
        guard let anchor else {return desk.panel == .memory}
        guard desk.session?.owner==anchor.owner,desk.session?.expired==false,
              anchor.words(in:desk.book) != nil else {return false}
        switch anchor.origin {
        case .answer(let id,_):return desk.panel == .voice && desk.voiceSelection==id
        case .session(let id,_):return desk.panel == .sessions && desk.sessionJob==id
        }
    }
    private var space:Space? {
        guard active else {return nil}
        return desk.account?.spaces.first{$0.id==(anchor?.space ?? desk.memorySpace)}
    }
    private var catalog:MemoryCatalog? {desk.book.memory}
    private var checked:MemoryPage? {
        guard active,let page,!desk.locked,desk.session?.expired==false,desk.session?.owner==page.owner,
              page.usable(in:desk.book,at:now) else {return nil}
        if let anchor,page.results?.contains(where:{$0.hit.space != anchor.space})==true {return nil}
        return page
    }
    private var scope:[String] {
        guard let id=space?.id else {return []}
        if anchor != nil {return catalog?.excluded.contains(id)==true ? []:[id]}
        return (desk.account?.spaces ?? []).filter{($0.id==id || selected.contains($0.id)) && catalog?.excluded.contains($0.id) != true}.map(\.id)
    }
    private var searchForm:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if let space,let account=desk.account {
                Section {
                    if anchor != nil {
                        Label(space.display(in:account.spaces),systemImage:"folder")
                    } else {
                        Picker("Project",selection:Binding(get:{space.id},set:{value in
                            reset();desk.memorySpace=value;selected=[];query="";context=nil;run("list")
                        })) {
                            ForEach(account.spaces){s in Text(s.display(in:account.spaces)).tag(s.id)}
                        }
                    }
                    Picker("Project memory",selection:$mode) {
                        ForEach(anchor==nil ? ["Find","Saved","Controls"]:["Find","Saved"],id:\.self){Text($0)}
                    }.pickerStyle(.segmented)
                }
                if working {ProgressView("Checking originals…")}
                if !notice.isEmpty {Text(notice).font(.callout).id(MemorySearchTarget.feedback)}
                if catalog?.excluded.contains(space.id)==true && mode != "Controls" {
                    Section {
                        Text("This project is excluded from memory and related search.")
                        Button("Show controls"){mode="Controls"}
                    }
                } else if mode=="Find" {
                    lookup(space,account)
                    if let value=checked,value.results != nil {matches(value)}
                } else if mode=="Saved" {
                    saved(space)
                } else {
                    MemoryControls(desk:desk,space:space,working:working,context:$context,now:now,action:{run($0,$1)}).id(space.id)
                    if let catalog {connection(catalog)}
                }
            } else {Text("Choose an active project to inspect its sources and preferences.")}
        }
        .scrollDismissesKeyboard(.interactively)
    }
    var body:some View {
        ScrollViewReader { reader in
            searchForm.onChange(of:page?.checked) { _,_ in
                // The query and controls can fill a compact screen. Only
                // move on a new, valid search, never on a refresh or edit.
                guard mode=="Find",let page=checked,let results=page.results else {return}
                if !notice.isEmpty {
                    reader.scrollTo(MemorySearchTarget.feedback,anchor:.center)
                } else if let first=results.first {
                    reader.scrollTo(MemorySearchTarget.passage(first.id),anchor:.center)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement:.keyboard) {
                if mode=="Find" {
                    Spacer()
                    Button("Done"){enteringQuery=false}.accessibilityIdentifier("memory.done")
                }
            }
        }
        .navigationDestination(isPresented:Binding(get:{reading != nil},set:{if !$0 {reading=nil}})) {
            if let reading {
                PassageScreen(desk:desk,space:reading.target.space,source:reading.citation.source,
                              citeInAnswer:{cite(reading)})
            }
        }
        .task {
            if cited {dismiss();return}
            guard active else {return}
            if anchor==nil && desk.memorySpace==nil {desk.memorySpace=desk.account?.spaces.first?.id}
            run("list")
            while !Task.isCancelled {
                try? await Task.sleep(for:.seconds(1))
                guard !Task.isCancelled else {return}
                now=Date()
                if let c=context,!c.active(desk.book.owner,desk.memorySpace ?? "",at:now) {context=nil}
                if page != nil,checked==nil {
                    reset();notice="Check the current sources again."
                }
            }
        }
        .onChange(of:anchor){_,_ in context=nil;query="";selected=[];reset()}
        .onChange(of:active){_,valid in if !valid {context=nil;query="";selected=[];reset()}}
        .onChange(of:phase){_,value in if value != .active {context=nil;reset()}}
        .onChange(of:context){old,next in
            if old != nil,old?.task==query,old != next {query="";reset()}
        }
        .onChange(of:desk.account?.cursor){_,_ in
            if !working,let page {
                if !page.valid(in:desk.book) || page.catalog.stamp != catalog?.stamp {
                    reset();notice="The workspace changed. Check the current sources again."
                }
            }
        }
        .onChange(of:desk.session){_,_ in context=nil;query="";selected=[];reset()}
        .onChange(of:desk.locked){_,locked in if locked {context=nil;reset()}}
        .onDisappear {context=nil;reset()}
        .confirmationDialog(permissionTitle,isPresented:Binding(get:{confirm != nil},set:{if !$0 {confirm=nil}}),
                            titleVisibility:.visible,presenting:confirm){call in
            if call.command["storeTextProof"] != nil {
                Button("Save passage in Pinecone"){start(call)}
            } else {
                Button(call.command.kind=="forget" ? "Forget":"Confirm",role:call.command.kind=="forget" ? .destructive:nil){start(call)}
            }
        } message:{call in
            switch call.command.kind {
            case "related":
                let words=call.command["query"]?.string ?? ""
                Text("Send “\(words)” to Pinecone for this search? Only passages you indexed in the selected projects are considered. This uses the connected allowance.")
            case "index":
                if call.command["storeTextProof"] != nil {
                    Text("Pinecone will save the words shown and their embedding for related search. Carry sends no audio. This uses the connected allowance. To remove the copy, choose Forget fact, then Check index.")
                } else {
                    Text("Pinecone will receive the selected words to generate a vector. The index stores the vector and opaque references. The source stays in your project. This uses the connected allowance.")
                }
            case "forget":Text("Carry will exclude this passage immediately. The original remains available to exact search. Use Check index to request and verify removal of the indexed copy.")
            default:Text("Carry will request any pending removals and check which entries are visible in Pinecone. This uses the connected allowance.")
            }
        }
    }
    private var permissionTitle:String {
        switch confirm?.command.kind {
        case "related":return "Look for related passages?"
        case "index":return confirm?.command["storeTextProof"] != nil ? "Save this text in Pinecone?":"Index this saved passage?"
        case "forget":return "Forget this saved fact?"
        default:return "Check the connected index?"
        }
    }
    @ViewBuilder private func lookup(_ space:Space,_ account:Account)->some View {
        Section {
            if let anchor,let words=anchor.suggestion(in:desk.book) {
                switch anchor.origin {
                case .session:Button("Use session goal"){query=words}
                case .answer:
                    Button("Use answer words"){query=words}
                    Text("Review up to 240 characters before searching. Your recording stays out of this search.").font(.caption)
                }
            }
            if let context,context.active(account.owner,space.id,at:now) {
                Text("For this session · "+context.task)
                Button("Use as my question"){query=context.task}
            }
            HStack(spacing:8) {
                TextField("Words to look up",text:$query,axis:.vertical).lineLimit(1...4)
                    .focused($enteringQuery).autocorrectionDisabled()
                    .accessibilityIdentifier("Words to look up")
                    .onChange(of:query){_,_ in if page?.results != nil || working {reset()}}
                if !query.isEmpty {
                    Button("Clear search",systemImage:"xmark.circle.fill"){query=""}
                        .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                        .frame(minWidth:44,minHeight:44).accessibilityIdentifier("memory.clear")
                }
            }
            if anchor==nil && account.spaces.count>1 {
                DisclosureGroup("Also search other projects") {
                    ForEach(account.spaces.filter{$0.id != space.id && catalog?.excluded.contains($0.id) != true}){p in
                        Toggle(p.display(in:account.spaces),isOn:Binding(get:{selected.contains(p.id)},set:{yes in
                            reset()
                            if yes {selected.insert(p.id)}else{selected.remove(p.id)}
                        })).disabled(!selected.contains(p.id) && selected.count>=11)
                    }
                }
            }
            let invalid=working || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || query.utf16.count>240 || scope.isEmpty
            Button("Find exact words",systemImage:"magnifyingglass"){lookup(false)}.disabled(invalid)
            if catalog?.connected==true,catalog?.paused==false {
                Button("Include related passages",systemImage:"text.magnifyingglass"){lookup(true)}.disabled(invalid)
            }
        } footer:{Text("Exact lookup uses current passages, open feedback and accessible files in these projects. A related search only uses passages you chose to index.")}
    }
    private func lookup(_ related:Bool) {
        enteringQuery=false
        let fields:SectionBlock=["spaces":.strings(scope),"query":.string(query)]
        run(related ? "related":"exact",fields)
    }
    private var retention:some View {
        Picker("Keep for",selection:$days){
            ForEach([1,7,30,90],id:\.self){n in Text(n==1 ? "1 day":"\(n) days").tag(n)}
        }
    }
    @ViewBuilder private func matches(_ value:MemoryPage)->some View {
        let results=value.results ?? []
        if !results.isEmpty {
            Section {
                if comparison.chosen != nil {
                    Label("Selected for this search",systemImage:"checkmark.circle")
                    Text("This choice does not change your sources or save a memory.").font(.footnote)
                } else if comparison.comparing {
                    Text("Compare dates and wording before choosing a passage.").font(.headline)
                } else if comparison.active {
                    Text("Choose another passage to compare.").font(.headline)
                } else if let clarify=value.clarify {Text(clarify).font(.headline)}
                if comparison.active {Button("Show all matches"){comparison=MemoryComparison()}}
                if !value.catalog.paused && !comparison.comparing && results.contains(where:{$0.fact==nil}) {retention}
            } header:{Text("Originals")} footer:{
                Text("One match per passage. Each project appears first, then saved passages and more recent sources. Recheck before using an excerpt.")
            }
            ForEach(comparison.visible(results)) {v in
                Section {
                    if let anchor,!comparison.comparing,let citation=v.citation(for:anchor,in:desk.book) {
                        MemoryResultRow(desk:desk,result:v,page:value,inspect:{
                            guard !working,!desk.busy,!desk.offline,let current=checked,current.usable(in:desk.book),
                                  current.results?.contains(where:{$0.id==v.id && $0.citation(for:anchor,in:desk.book)==citation})==true else {
                                reset();notice="Check the current answer and source again.";return
                            }
                            reading=Reading(target:anchor,citation:citation)
                        })
                    } else {MemoryResultRow(desk:desk,result:v,page:value)}
                    if results.count>1 && comparison.chosen==nil {
                        Button {
                            guard checked != nil else {reset();return}
                            comparison.select(v.id,from:results)
                        } label:{
                            if comparison.comparing {Label("Choose this passage",systemImage:"checkmark.circle")}
                            else if comparison.first==v.id {Label("Remove from comparison",systemImage:"minus.circle")}
                            else if comparison.active {Label("Compare these two",systemImage:"rectangle.split.2x1")}
                            else {Label("Compare with another",systemImage:"rectangle.split.2x1")}
                        }.disabled(working)
                    }
                    if v.fact==nil,!value.catalog.paused,!comparison.comparing {
                        Button("Remember this passage") {
                            guard checked != nil else {reset();return}
                            run("pin",["link":.object(v.link),"proof":.string(v.proof),"days":.int(days)])
                        }.disabled(working)
                    }
                }
            }
        }
    }
    private func cite(_ selected:Reading)->Bool {
        let target=selected.target
        guard active,case .answer(let id,_)=target.origin,anchor==target,!desk.busy,!desk.offline,
              let words=target.words(in:desk.book),let expected=desk.book.voice(id),expected.citation==nil else {return false}
        var proposal=expected
        let text=proposal.item.source+" "+words
        guard proposal.turn.rewrite.isEmpty || proposal.turn.rewrite.utf8.elementsEqual(text.utf8) else {
            desk.message="Your wording changed. Check the proposed edit before citing this passage.";return false
        }
        proposal.citation=selected.citation
        proposal.turn.rewrite=text
        guard selected.citation.matches(proposal,in:desk.book) else {
            desk.message="Check the current answer and source again.";return false
        }
        cited=desk.editVoice(id){draft in
            guard draft==expected else {throw CarryIssue.unconfirmed}
            draft=proposal
        }
        return cited
    }
    @ViewBuilder private func saved(_ space:Space)->some View {
        Section {
            Button("Check saved facts"){run("list")}.disabled(working)
            retention
        } footer:{Text("A saved fact points to its original. You can confirm a new retention period or forget it without deleting the source.")}
        if let value=checked {
            let entries=value.facts.filter{$0.space==space.id}
            if entries.isEmpty {Text("No saved passages in this project. Use Find to remember one.")}
            ForEach(entries){f in
                Section(f.title ?? "Source unavailable") {
                    Text(f.kind.capitalized+" · saved "+f.at.asDate.formatted()).font(.footnote)
                    Text(f.status)
                    if let t=f.lastUse {Text("Last used "+t.asDate.formatted()).font(.footnote)}
                    if let t=f.indexedAt {Text("Sent "+t.asDate.formatted()).font(.footnote)}
                    if let t=f.checkedAt {Text("Last change "+t.asDate.formatted()).font(.footnote)}
                    Text("Expires "+f.expires.asDate.formatted()).font(.footnote)
                    if f.state=="current" {
                        Button("Inspect and compare"){mode="Find";run("inspect",["fact":.string(f.id)])}.disabled(working)
                        Button("Keep for \(days) more "+(days==1 ? "day":"days")){
                            run("keep",["fact":.string(f.id),"days":.int(days)])
                        }.disabled(working)
                        if value.catalog.connected,f.index=="off",!value.catalog.paused {
                            if value.catalog.storesText==true && f.mayStoreText != true {
                                Text("This passage is outside the approved index scope. Exact lookup is available.").font(.footnote)
                            } else if let item=value.results?.first(where:{$0.fact==f.id}) {
                                Text(item.hit.excerpt.match).textSelection(.enabled)
                                if value.catalog.storesText==true {
                                    Text("Related search saves a copy of these words in Pinecone.").font(.footnote)
                                    Button("Review text storage") {
                                        run("index",["fact":.string(f.id),"storeTextProof":.string(item.proof)])
                                    }.disabled(working)
                                } else {
                                    Button("Index these words"){run("index",["fact":.string(f.id)])}.disabled(working)
                                }
                            } else {Button("Preview for related search"){run("inspect",["fact":.string(f.id)])}.disabled(working)}
                        }
                    } else {Text("The original changed or access ended. Use Find for a current passage.")}
                    Button("Forget fact",role:.destructive){run("forget",["fact":.string(f.id)])}
                }
            }
        }
    }
    @ViewBuilder private func connection(_ c:MemoryCatalog)->some View {
        Section("Related search") {
            Text(c.connected ? "Pinecone gateway configured":"No connected index. Exact lookup is available.")
            if c.storesText==true {Text("Pinecone stores only passages you separately approve for related search.").font(.footnote)}
            if c.removing>0 {Text("\(c.removing) excluded from search, awaiting confirmed removal.")}
            if c.connected {
                Text("\(c.remainingRequests ?? 0) requests and \(c.remainingCharacters ?? 0) characters remaining today.").font(.footnote)
                Button("Check index"){run("check")}.disabled(working)
            }
        }
    }
    private func run(_ kind:String,_ fields:SectionBlock=[:]) {
        var b=fields
        let cost=["index","check","related"].contains(kind)
        if cost {b["consent"] = .bool(true)}
        let call=MemoryCall(owner:desk.book.owner,version:catalog?.version ?? 0,kind:kind,fields:b)
        if cost || kind=="forget" {confirm=call}
        else {start(call)}
    }
    private func reset() {
        request=UUID();page=nil;notice="";working=false;confirm=nil;comparison=MemoryComparison()
    }
    private func start(_ call:MemoryCall) {
        guard active,call.owner==desk.book.owner else {reset();return}
        if let anchor,["exact","related"].contains(call.command.kind),
           call.command["spaces"] != Value.strings([anchor.space]) {reset();return}
        let token=UUID()
        request=token;working=true;notice="";page=nil;comparison=MemoryComparison()
        Task {
            let value=await desk.memoryCommand(call)
            guard request==token,active,!desk.locked else {return}
            working=false
            guard let value else {notice="Unable to recheck this workspace. No cached passages are shown.";return}
            now=Date();page=value;notice=value.notice ?? ""
            if call.command.kind=="pin" {mode="Saved"}
            if ["exclude","pause","forget"].contains(call.command.kind) {context=nil;selected=[]}
        }
    }
}

private struct MemoryResultRow:View {
    @Bindable var desk:Desk
    let result:MemoryResult
    let page:MemoryPage
    var inspect:(()->Void)? = nil
    private var h:SearchHit {result.hit}
    private var excerpt:AttributedString {
        var selection=AttributedString(h.excerpt.match)
        selection.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString(h.excerpt.before)+selection+AttributedString(h.excerpt.after)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text(h.project+" · "+h.at.asDate.formatted(date:.abbreviated,time:.shortened)).font(.footnote).foregroundStyle(.secondary)
            Text(h.title).font(.headline)
            Text(h.location+" · "+result.reason).font(.footnote)
            Text(excerpt).font(.system(.body,design:.serif)).textSelection(.enabled)
        }.id(MemorySearchTarget.passage(result.id))
        if let s=h.source {
            if let inspect {
                Button("Open original · version "+s.revision,action:inspect).disabled(desk.offline || desk.busy)
                Text("Open the original to cite this passage in your answer.").font(.footnote)
            } else {
                NavigationLink("Open original · version "+s.revision) {
                    PassageScreen(desk:desk,space:h.space,source:s)
                }
            }
        } else {
            Button(h.thread==nil ? "Open paragraph · revision \(h.revision ?? 0)":"Open original discussion"){
                desk.openMemory(result,from:page)
            }
        }
    }
}
