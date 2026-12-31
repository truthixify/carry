import SwiftUI
struct ShareForm:View {
    let desk:Desk
    let account:Account
    let start:SharedTarget?
    let submitted:()->Void
    @State private var code=""
    @State private var space=""
    @State private var note=""
    @State private var role="viewer"
    @State private var days=7
    @State private var flags=[String:Bool]()
    @State private var plan:SharePlan?
    @State private var approved=false
    private var transfer:Bool {role=="transfer"}
    private var selected:Space? {account.spaces.first{$0.id==space}}
    private var allowed:[Note] {account.notes.filter{$0.space==space && selected?.organization?.items[$0.id]?.private != true}}
    private var recipient:String {code.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()}
    var body:some View {
        if account.spaces.isEmpty {Text("Create a project to invite a participant.")}
        else if let plan {preview(plan)}
        else {
            Section("New invitation") {
                TextField("Recipient’s sharing address",text:$code,axis:.vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                Picker("Project",selection:$space) {
                    ForEach(account.spaces){Text($0.display(in:account.spaces)).tag($0.id)}
                }.onChange(of:space){ if !allowed.contains(where:{$0.id==note}) {note=""} }
                if !transfer {
                    Picker("Include",selection:$note) {
                        Text("Current non-private notes").tag("")
                        ForEach(allowed){Text($0.title.noteTitle).tag($0.id)}
                    }
                }
                Picker("Role",selection:$role) {
                    ForEach(shareRoles+["transfer"],id:\.self){Text($0=="transfer" ? "New owner":$0.capitalized).tag($0)}
                }
                Picker(transfer ? "Offer expires in":"Access expires in",selection:$days) {
                    ForEach([1,7,14,30,90,365],id:\.self){Text(String($0)+($0==1 ? " day":" days")).tag($0)}
                }
                Text(shareDescription(role)).font(.footnote)
            }
            .onAppear {
                if space.isEmpty {
                    space=start?.space ?? desk.space?.id ?? account.spaces.first?.id ?? ""
                    if let key=start?.note,allowed.contains(where:{$0.id==key}) {note=key}
                }
            }
            if transfer {
                Section {Text("Review all files, recordings, earlier versions and discussions. Move private notes out first.")}
            } else {
                Section("Optional access") {
                    ForEach(shareFlags,id:\.0) {key,label in
                        Toggle(label,isOn:Binding(get:{flags[key] ?? false},set:{v in
                            flags[key]=v
                            if key=="files" && !v {flags["recordings"]=false;flags["downloads"]=false}
                        })).disabled(["downloads","recordings"].contains(key) && flags["files"] != true)
                    }
                }
            }
            Section {
                Button("Preview access") {Task {await inspect()}}
                    .disabled(desk.busy || UUID(uuidString:recipient)==nil || (!transfer && allowed.isEmpty))
            }
        }
    }
    private func inspect() async {
        var s:SectionBlock=["space":.string(space),"recipient":.string(recipient),"role":.string(role),
            "expires":.int(Int(Date().timeIntervalSince1970*1000)+days*86_400_000)]
        for (key,_) in shareFlags {s[key] = .bool(transfer || flags[key]==true)}
        if !transfer && !note.isEmpty {s["note"] = .string(note)}
        approved=false
        plan=await desk.projectCall(ShareCall(action:"previewShare",owner:account.owner,scope:s))?.sharePlan
    }
    @ViewBuilder private func preview(_ p:SharePlan)->some View {
        Section("Invitation preview") {
            Text(p.title).font(.title3)
            Text("To "+(p.scope["recipient"]?.string ?? "")).font(.callout.monospaced()).privacySensitive()
            let expiry=Date(timeIntervalSince1970:Double(p.scope["expires"]?.integer ?? 0)/1000)
            Text(role.capitalized+" · Expires "+expiry.formatted())
            Text(shareDescription(role))
        }
        Section("Included notes") {
            ForEach(p.items){Text($0.title.noteTitle+" · Revision "+String($0.revision))}
            if p.excluded>0 {Text(String(p.excluded)+" private or removed items excluded.")}
            if !transfer {Text("Later revisions will be visible. New notes and files need new permission.").font(.footnote)}
        }
        Section("Files and earlier work") {
            if p.attachments.isEmpty {Text("No original files")}
            ForEach(p.attachments){Text($0.name+" · Revision "+$0.revision)}
            ForEach(shareFlags,id:\.0) {key,name in
                Label(name,systemImage:p.scope[key] == .bool(true) ? "checkmark.circle":"minus.circle")
            }
            Text(String(p.threads)+" earlier discussions")
        }
        Section {
            if transfer {Toggle("I understand I lose access after acceptance",isOn:$approved)}
            Button(transfer ? "Offer ownership":"Send invitation") {
                Task {
                    let c:SectionBlock=["kind":.string("invite"),"scope":.object(p.scope),"proof":.string(p.proof)]
                    if await desk.collaborate(c) {submitted()}
                }
            }.disabled(desk.busy || (transfer && !approved))
            Button("Edit invitation"){plan=nil}.disabled(desk.busy)
        }
    }
}
