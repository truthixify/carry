import SwiftUI

struct Claim:Codable,Identifiable {
    let claim,note,space,state,reason,atSave:String
    let source:SectionBlock
    var block:String?
    var current,fileName,decision,task:String?
    var savedBy,beforeDigest,afterDigest:String?
    var savedAt,checkedAt:Int64?
    var documentRevision:Int?
    func concerns(_ review:Review,in original:Note)->Bool {
        guard review.write.space==space,review.write.note==note,note==original.id,
              let block else {return false}
        if review.write.block==block {return true}
        guard let sections=review.write.blocks else {return false}
        return sections.first{$0.key==block} != original.blocks.first{$0.key==block}
    }
    var before,after:Reading?
    var id:String {claim}
    var cited:String {source["revision"]?.string ?? ""}
    struct Reading:Codable {
        let value:String
        let `where`:String
        var unit:String?
        var label:String {value+(unit.map{" "+$0} ?? "")}
    }
    var refreshed:SectionBlock? {
        guard let current,after != nil else {return nil}
        return source.setting("revision",.string(current)).setting("capturedAt",.int(Int(Date().timeIntervalSince1970*1000)))
    }
}
struct EvidenceCall:WorkspaceCall {
    let action="evidence"
    var owner:String?
    let space:String
    var operation:String?=newID()
    let command:SectionBlock
}
struct EvidencePicker:View {
    @Bindable var desk:Desk
    let space:String
    @Binding var selected:SectionBlock?
    @Binding var waiting:Bool
    var pinned:EvidenceFile?
    var suggested:EvidenceCell?
    @State private var file=""
    @State private var source:FileViewData?
    @State private var issue=""
    @State private var key=0
    @State private var column=1
    @State private var units = -1
    @State private var row = -1
    @State private var passage:EvidencePassage.ID?
    @State private var shown=30
    @State private var loaded:EvidenceFile?
    @State private var retry=0
    private struct Load:Equatable {
        let target:EvidenceFile?
        let retry:Int
    }
    @State private var query=""
    private var choices:[FileInfo] {
        guard !desk.locked,let account=desk.account,account.owner==desk.session?.owner else {return []}
        return account.library?.files?.filter{EvidenceFile($0,space:space,in:account) != nil} ?? []
    }
    private var selection:EvidenceFile? {
        if let pinned {return choices.contains(pinned.meta) && pinned.accepts(pinned.meta,account:desk.account) ? pinned:nil}
        guard let chosen=choices.first(where:{$0.file==file}) else {return nil}
        return EvidenceFile(chosen,space:space,in:desk.account)
    }
    var body:some View {
        let target=selection
        Group {
            if let pinned {
                Text(pinned.meta.name+" · v"+pinned.meta.revision).font(.headline)
                Text(pinned.meta.source).font(.caption).foregroundStyle(.secondary)
            } else if !choices.isEmpty {
                Picker("Evidence file",selection:Binding(get:{target==nil ? "":file},set:{value in
                    if file != value {file=value;reset()}
                })) {
                    Text("Choose a source").tag("")
                    ForEach(choices) {Text($0.name+" · Revision "+$0.revision).tag($0.file)}
                }
            }
            if let target,target==loaded,let source,target.accepts(source.meta,account:desk.account),
               let data=source.details {
                if let headers=data.headers,let rows=data.rows {table(headers,rows)}
                else {lines(data.locations)}
            } else if pinned != nil,target==nil {
                Text("This source is unavailable. Choose another file.")
            } else if !file.isEmpty,target==nil {
                Label("This source is unavailable. Choose another file.",systemImage:"lock")
                Button("Clear source selection"){file="";reset()}
            } else if (pinned != nil || !file.isEmpty) && issue.isEmpty { ProgressView("Opening source") }
            if !issue.isEmpty {
                Text(issue).foregroundStyle(.secondary)
                if target != nil,loaded==nil {Button("Retry source"){retry+=1}}
            }
        }
        .task(id:Load(target:target,retry:retry)) {
            reset()
            guard let target else {return}
            let chosen=target.meta
            let data=await desk.readFile(space,chosen.file,chosen.revision)
            guard !Task.isCancelled,target==selection else {return}
            guard let data,data.details != nil,target.accepts(data.meta,account:desk.account) else {
                issue=String(localized:"Can’t open this source. Choose another file or try again.")
                return
            }
            loaded=target
            source=data
            if let headers=data.details?.headers,let rows=data.details?.rows {
                if let suggested,let k=headers.firstIndex(of:suggested.key),let v=headers.firstIndex(of:suggested.column),
                   let index=rows.firstIndex(where:{$0.indices.contains(k) && $0[k]==suggested.row}) {
                    key=k;column=v;row=index
                }
                let unit=headers.firstIndex(where:{["unit","units"].contains($0.lowercased())})
                units=unit.flatMap{$0==key || $0==column ? nil:$0} ?? -1
                if row>=0 {chooseCell(headers,rows)}
            }
        }
    }
    private func reset() {
        loaded=nil;source=nil;selected=nil;waiting = pinned != nil || !file.isEmpty;issue="";query="";shown=30;key=0;column=1;units = -1;row = -1;passage=nil
    }
    private func pick(_ position:SectionBlock) {
        guard !desk.locked,let loaded,selection==loaded,let meta=source?.meta,
              let ref=loaded.reference(for:position,received:meta,account:desk.account) else {reset();return}
        selected=ref
        issue="";waiting=false
    }
    @ViewBuilder private func table(_ headers:[String],_ rows:[[String]])->some View {
        Group {
            Picker("Key column",selection:$key) {ForEach(headers.indices,id:\.self){Text(headers[$0]).tag($0)}}
            Picker("Value column",selection:$column) {ForEach(headers.indices,id:\.self){Text(headers[$0]).tag($0)}}
            Picker("Units column",selection:$units) {
                Text("No units").tag(-1)
                ForEach(headers.indices,id:\.self){Text(headers[$0]).tag($0)}
            }
            Picker("Row key",selection:$row) {
                Text("Choose a row").tag(-1)
                ForEach(rows.indices,id:\.self) {i in
                    if rows[i].indices.contains(key) {Text(rows[i][key]).tag(i)}
                }
            }
            if rows.indices.contains(row),rows[row].indices.contains(column) {Text("Selected value · "+rows[row][column])}
        }.onChange(of:[key,column,row,units]) {chooseCell(headers,rows)}
    }
    private func chooseCell(_ headers:[String],_ rows:[[String]]) {
        guard source != nil else {return}
        waiting=true;selected=nil;issue=""
        guard rows.indices.contains(row) else {return}
        guard let cell=EvidenceCell(headers,rows:rows,key:key,row:row,column:column,units:units) else {
            issue=String(localized:"Choose distinct columns with unique headings and a unique, nonempty row and value.")
            return
        }
        pick(cell.position)
    }
    @ViewBuilder private func lines(_ locations:[FileViewData.Location])->some View {
        TextField("Find evidence",text:Binding(get:{query},set:{value in
            guard value != query else {return}
            query=value;passage=nil;selected=nil;waiting=true;shown=30
        })).textInputAutocapitalization(.never).autocorrectionDisabled()
            .accessibilityIdentifier("evidence.query")
        let all=EvidencePassage.choices(locations,query:query,limit:shown+1)
        let whole=query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        if all.isEmpty {
            Text("No matching passage. Try a shorter phrase or choose another source.")
        } else {
            Text(whole ? "Choose a whole line or page, or search to cite just a phrase.":"Select the exact occurrence to cite.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(all.prefix(shown)){item in
                Button {
                    passage=item.id
                    pick(item.position)
                } label:{
                    HStack {
                        Image(systemName:passage==item.id ? "checkmark.circle.fill":"circle")
                        VStack(alignment:.leading,spacing:4) {
                            Text(item.label+" · "+item.rangeLabel).font(.caption.weight(.medium))
                            Text(item.preview).font(.callout).foregroundStyle(.primary)
                            if item.id.end-item.id.start>16000 {Text("Search for a shorter passage.").font(.footnote)}
                        }
                    }.contentShape(Rectangle())
                }.disabled(item.id.end-item.id.start>16000)
                    .accessibilityIdentifier("evidence.passage."+String(item.id.location)+"."+String(item.id.start))
            }
            if all.count>shown {Button("More passages"){shown+=30}}
        }
    }
}

struct EvidenceResolution:View {
    @Bindable var desk:Desk
    let item:Decision
    let claim:Claim
    let note:Note
    @State private var inspected:String?
    @State private var action=""
    @State private var text=""
    @State private var reason=""
    @State private var source:SectionBlock?
    @State private var waiting=false
    private var anchor:SectionBlock? {note.blocks.first{$0.key==claim.id}}
    private var excerpt:String {anchor?["excerpt"]?.string ?? ""}
    private var pending:Bool {desk.book.draft(note.id) != nil}
    private var selectedCurrent:Bool {
        guard let source,!waiting else {return false}
        return EvidenceFile.current(source,in:claim.space,account:desk.account)
    }
    private var stamp:String {item.id+"."+String(item.version)+"."+String(note.revision)+"."+(claim.current ?? "unavailable")}
    private var stale:Bool {inspected != nil && inspected != stamp}
    @ViewBuilder private func open(_ label:String,_ revision:String,_ digest:String?) ->some View {
        if let space=desk.account?.spaces.first(where:{$0.id==claim.space}),let file=claim.source["file"]?.string,
           let digest,desk.account?.library?.files?.contains(where:{$0.file==file && $0.space==space.id})==true {
            NavigationLink(label+" · "+revision) {
                SourceReader(desk:desk,space:space,file:file,initial:revision,digest:digest)
            }
        }
    }
    var body:some View {
        Section("Your words · Revision "+String(note.revision)) {
            Text(excerpt).font(.system(.title3,design:.serif))
            if let version=claim.documentRevision {
                Text("Cited in note revision \(version)"+(claim.savedBy.map{" on "+$0} ?? "")).font(.footnote)
            }
            Text(claim.reason)
            if let name=claim.fileName {Label(name,systemImage:"doc.text.magnifyingglass")}
            if let before=claim.before {
                Text("As cited · "+claim.cited+" · "+before.label)
                Text(before.where).font(.caption)
                open("Open cited file",claim.cited,claim.beforeDigest)
            }
            if let after=claim.after {
                Text("Current · "+(claim.current ?? "")+" · "+after.label).fontWeight(.semibold)
                Text(after.where).font(.caption)
                if let revision=claim.current {open("Open current file",revision,claim.afterDigest)}
            }
            if let file=claim.source["file"]?.string,let digest=claim.beforeDigest,
               let latest=desk.account?.library?.files?.first(where:{$0.file==file && $0.space==claim.space}),
               latest.revision==claim.current,latest.digest==claim.afterDigest,latest.revision != claim.cited,
               let target=EvidenceFile(latest,space:claim.space,in:desk.account) {
                NavigationLink("Compare revisions") {
                    CompareSources(desk:desk,target:target,revision:claim.cited,digest:digest)
                }.disabled(stale || desk.offline)
            }
            Text("Viewed "+claim.cited+" · At save "+claim.atSave).foregroundStyle(.secondary)
            if pending {Text("Save the local draft before resolving this citation.")}
            if stale {
                Text("The note or source changed while you were reading. Check both versions again.")
                Button("Use the latest comparison"){inspected=stamp;action="";source=nil}
            }
        }.onAppear {if inspected==nil {inspected=stamp}}
        let related=(desk.account?.reviews ?? []).filter{claim.concerns($0,in:note)}
        if !related.isEmpty {
            Section("Separate writing decision") {
                Text("Resolving the citation leaves the competing edit in Review.")
                ForEach(related){review in
                    Button("Compare edit from "+(review.member ?? review.author)) {
                        desk.reviewsID=review.id;desk.panel = .review
                    }
                }
            }
        }
        Section {
            if action=="edit" {
                TextField("Replacement wording",text:$text,axis:.vertical)
                Button("Save and re-cite") {resolve()}.disabled(text.isEmpty || text==excerpt || text.utf16.count>16000)
            } else if action=="keep" {
                TextField("Why keep these words?",text:$reason,axis:.vertical)
                Button("Keep with explanation") {resolve()}.disabled(reason.isEmpty || reason.utf16.count>1000)
            } else if action=="remove" {
                Text("Remove only this citation. Keep the wording in the note.")
                Button("Confirm removal",role:.destructive) {resolve()}
            } else if action=="reattach" {
                EvidencePicker(desk:desk,space:claim.space,selected:$source,waiting:$waiting)
                Button("Confirm reference") {resolve()}.disabled(!selectedCurrent)
            } else {
                if anchor?["detached"] != .bool(true) {
                    if claim.refreshed != nil { Button("Edit and re-cite") {text=excerpt;action="edit"} }
                    Button("Choose another source") {source=nil;action="reattach"}
                }
                Button("Keep wording") {action="keep"}
                Button("Remove citation") {action="remove"}
                if item.state=="open" {Button("Defer") {Task {await desk.decide(item.space,item.command("defer"))}}}
            }
            if !action.isEmpty {Button("Cancel") {action=""}}
        }.disabled(pending || desk.busy || stale || !desk.stored)
    }
    private func resolve() {
        guard !stale,!pending,!desk.locked,desk.account?.owner==item.owner,
              claim.space==item.space,note.space==claim.space,note.id==claim.note,
              desk.book.note(note.id)?.revision==note.revision,
              action != "reattach" || selectedCurrent else {return}
        var c:SectionBlock=["kind":.string(action),"claim":.string(claim.id),"note":.string(note.id),
            "base":.int(note.revision),"version":.int(item.version),"decision":.string(item.id)]
        if let revision=claim.current {c["comparedRevision"] = .string(revision)}
        if action=="edit",let link=claim.refreshed {c["text"] = .string(text);c["evidence"] = .object(link)}
        if action=="keep" {c["reason"] = .string(reason)}
        if action=="reattach",let source {c["evidence"] = .object(source)}
        let request=EvidenceCall(owner:item.owner,space:item.space,command:c)
        Task {_=await desk.projectCall(request)}
    }
}
