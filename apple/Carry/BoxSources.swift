import SwiftUI

struct BoxCall:WorkspaceCall {
    let action:String
    var owner:String?
    let space:String
    var operation,decision:String?
    var command:SectionBlock?
}
struct BoxSource:Codable,Identifiable {
    let account,label,item,grant:String
    let sample:Bool
    let folder:String?
    var id,file,revision,purpose,scenario,status,statusText,name:String?
    var space:String?
    var checkedAt:Int64?
}

extension Account {
    var availableBoxes:[BoxSource] {
        (library?.boxOptions ?? []).filter{!$0.sample || identity=="development"}
    }
}

struct BoxSelection:Decodable,Equatable {
    let account,item,name,revision,proof:String
    let bytes:Int
    func matches(_ option:BoxSource)->Bool {
        account==option.account && item==option.item && !name.isEmpty &&
        !revision.isEmpty && revision.utf8.count<=30 && revision.utf8.allSatisfy{(48...57).contains($0)} &&
        proof.utf8.count==64 && proof.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)} &&
        (0...PickedSource.limit).contains(bytes)
    }
}
struct BoxInspection:WorkspaceCall {
    let action="inspectBox"
    let owner:String?
    let space,account:String
    var operation:String? {nil}
}

private struct SelectBoxFile:View {
    @Bindable var desk:Desk
    let space:Space
    let option:BoxSource
    let complete:()->Void
    @Environment(\.scenePhase) private var phase
    @State private var purpose=""
    @State private var output=false
    @State private var retry=0
    @State private var failed=false
    @State private var checked=""
    @State private var preview:BoxSelection?
    @State private var pending:BoxCall?

    private var supported:Bool {desk.account?.library?.boxInspection==true}
    private var active:Bool {
        guard phase == .active,!desk.locked,!desk.offline,let account=desk.account,
              account.owner==desk.session?.owner,desk.session?.expired==false,
              account.spaces.contains(where:{$0.id==space.id}) else {return false}
        return account.availableBoxes.contains{$0.account==option.account && $0.item==option.item &&
            $0.sample==option.sample && $0.folder==option.folder && $0.label==option.label}
    }
    private var checkID:String {
        guard active,supported,let user=desk.account else {return "inactive"}
        return [user.owner,user.device,space.id,option.account,option.item,String(retry)].joined(separator:"/")
    }
    private var canImport:Bool {
        active && desk.stored && !desk.busy && !purpose.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        purpose.utf16.count<=120 && (!supported || checked==checkID && preview?.matches(option)==true)
    }
    var body:some View {
        Group {
            Text("\(option.sample ? "Simulated grant":"Provider grant") · \(option.grant) can read and write across this account. Carry will read only file \(option.item) for this project.")
                .task(id:checkID) {await inspect()}
            if !active {Text("Reconnect to check this file.")}
            else if supported {
                if checked==checkID,let preview,preview.matches(option) {
                    VStack(alignment:.leading,spacing:5) {
                        Text(preview.name).font(.headline)
                        Text("Revision "+preview.revision+" · "+ByteCountFormatter.string(fromByteCount:Int64(preview.bytes),countStyle:.file))
                            .font(.footnote)
                    }
                } else if !failed {ProgressView("Checking file details")}
                if failed {Button("Check file again"){retry+=1}.disabled(desk.busy)}
            }
            TextField("Intended use",text:$purpose).accessibilityIdentifier("Box purpose")
            if let folder=option.folder {
                Toggle("Allow separate copies in folder "+folder+". Each copy needs approval.",isOn:$output)
            }
            Button(option.sample ? "Import sample file":"Connect selected file",action:connect).disabled(!canImport)
        }
    }
    private func inspect() async {
        let identity=checkID
        guard identity != checked else {return}
        preview=nil;failed=false;checked=""
        guard supported,active,let owner=desk.account?.owner else {return}
        let call=BoxInspection(owner:owner,space:space.id,account:option.account)
        let result=await desk.readBound(call)?.boxSelection
        guard !Task.isCancelled,identity==checkID else {return}
        checked=identity
        if let result,result.matches(option) {preview=result}
        else {failed=true}
    }
    private func connect() {
        guard canImport,let owner=desk.account?.owner else {return}
        var command:SectionBlock=["kind":.string("connect"),"purpose":.string(purpose),"account":.string(option.account),
                                  "exportCopies":.bool(output && option.folder != nil)]
        if supported,let preview {command["selection"] = .string(preview.proof)}
        let call=pending?.command==command && pending?.owner==owner && pending?.space==space.id ?
            pending!:BoxCall(action:"box",owner:owner,space:space.id,operation:newID(),command:command)
        pending=call
        Task {
            let response=await desk.projectCall(call)
            guard owner==desk.account?.owner else {return}
            if response?.receipt?.fileRevision != nil {complete()}
            else if supported {preview=nil;failed=true}
        }
    }
}

struct BoxSources:View {
    @Bindable var desk:Desk
    let space:Space
    @State private var chosen=""
    private var connections:[BoxSource] {desk.account?.library?.box?.filter{$0.space==space.id} ?? []}
    private var options:[BoxSource] {
        (desk.account?.availableBoxes ?? []).filter { option in !connections.contains{$0.account==option.account} }
    }
    var body:some View {
        Form {
            if !desk.message.isEmpty {Notice(desk:desk)}
            if desk.account?.identity=="development",desk.account?.availableBoxes.contains(where:{!$0.sample}) != true {
                Text("Sample accounts only. No live Box account is connected.").foregroundStyle(.secondary)
            }
            ForEach(connections) { link in
                BoxConnection(desk:desk,space:space,link:link)
            }
            if !options.isEmpty {
                Section("Choose a source for "+space.title) {
                    if desk.account?.library?.boxInspection==true {
                        Text("Choosing an account checks file details. Carry reads the contents only after you confirm.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker("Box account",selection:$chosen) {
                        Text("Choose account").tag("")
                        ForEach(options,id:\.account) {Text($0.label).tag($0.account)}
                    }.accessibilityIdentifier("Box account").disabled(desk.busy)
                    if let option=options.first(where:{$0.account==chosen}) {
                        SelectBoxFile(desk:desk,space:space,option:option) {chosen=""}
                            .id([desk.account?.owner ?? "",desk.account?.device ?? "",space.id,option.account,option.item,option.folder ?? ""])
                    }
                }
            }
        }.navigationTitle("Box sources").navigationBarTitleDisplayMode(.inline)
    }
}

private struct BoxConnection:View {
    @Bindable var desk:Desk
    let space:Space
    let link:BoxSource
    @State private var removal=false
    @State private var preparing=false
    @State private var copyName="Study notes"
    @State private var note=""
    var body:some View {
        Section(link.label) {
            Text((link.name ?? "File")+" · Revision "+(link.revision ?? "unavailable"))
            Text(link.purpose ?? "")
            Text(link.grant+" · Read file "+link.item).font(.footnote)
            if let folder=link.folder {Text("Approved copies to folder "+folder).font(.footnote)}
            else {Text("No exports").font(.footnote)}
            Text(link.statusText ?? "").foregroundStyle(.secondary)
            if let checked=link.checkedAt {Text("Last checked \(checked.asDate.formatted())").font(.caption)}
            if link.sample {Text("Box sample").font(.caption)}
            if link.sample,desk.account?.identity=="development",link.status != "revoked" {
                Menu("Simulate a provider change") {
                    Button("Rename file") {simulate("renamed")}
                    Button("New revision") {simulate("revised")}
                    Button("Expire access") {simulate("expired")}
                    Button("Revoke permission") {simulate("revoked")}
                }
            }
            if link.status != "revoked" {Button("Refresh file") {send("refresh")}.disabled(desk.offline)}
            if let file=link.file,let found=desk.account?.library?.files?.first(where:{$0.file==file && $0.space==space.id && $0.revision==link.revision}) {
                NavigationLink("Inspect source") {
                    SourceReader(desk:desk,space:space,file:file,initial:found.revision,digest:found.digest)
                }
                if desk.schedule?.available==true,found.readableBrief {
                    Button("Prepare a session",systemImage:"calendar.badge.clock") {desk.sessions(file:found.id)}
                        .disabled(desk.offline)
                }
                if link.folder != nil,(!link.sample || desk.account?.identity=="development") {
                    if preparing {copy}
                    else {Button("Export a copy") {note=desk.book.current?.space==space.id ? desk.book.current?.id ?? "":"";preparing=true}}
                }
            }
            Button("Remove connection",role:.destructive) {removal=true}
                .confirmationDialog("Stop file access and cancel pending exports?",isPresented:$removal,titleVisibility:.visible) {
                    Button("Remove connection",role:.destructive) {send("disconnect")}
                } message:{Text("Copies already delivered stay at their destination.")}
        }.disabled(desk.busy)
    }
    @ViewBuilder var copy:some View {
        let notes=desk.account?.notes.filter{$0.space==space.id} ?? []
        Text("Copy the saved title, paragraphs, lists and tables as plain text. Up to 2,000 characters. A unique suffix protects existing files.")
        Picker("Saved note",selection:$note) {
            Text("Choose a note").tag("")
            ForEach(notes) {Text($0.title.noteTitle).tag($0.id)}
        }
        TextField("Copy name",text:$copyName)
        if let n=notes.first(where:{$0.id==note}) {
            Button("Preview copy") {send("preview",["note":.string(n.id),"base":.int(n.revision),"name":.string(copyName)])}
                .disabled(copyName.isEmpty || copyName.utf16.count>90)
        }
        Button("Cancel export") {preparing=false}
    }
    private func simulate(_ example:String) {send("simulate",["scenario":.string(example)])}
    private func send(_ kind:String,_ extra:SectionBlock=[:]) {
        guard let id=link.id else {return}
        let input=extra.setting("kind",.string(kind)).setting("connection",.string(id))
        let call=BoxCall(action:"box",owner:desk.account?.owner,space:space.id,operation:newID(),command:input)
        Task {
            if let reply=await desk.projectCall(call) {
                if let decision=reply.receipt?.decision {desk.inbox(decision)}
                else if kind=="simulate" {desk.message="Sample changed. Refresh to check this source."}
            }
        }
    }
}
