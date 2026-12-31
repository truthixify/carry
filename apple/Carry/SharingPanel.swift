import SwiftUI

struct SharingPanel:View {
    @Bindable var desk:Desk
    let account:Account
    let feedback:Bool
    @Environment(\.scenePhase) var scene
    @State private var tab="Received"
    @State private var list:Participation?
    @State private var target:SharedTarget?
    @State private var scope:SharedTarget?
    @State private var booted=false
    @State private var tick=0
    @State private var result=""
    private var received:[Invitation] {list?.invitations.filter{!$0.issued} ?? []}
    private var issued:[Invitation] {list?.invitations.filter{$0.issued} ?? []}
    var body:some View {
        Group {
            if let target {
                FeedbackRoom(desk:desk,account:account,start:target,back:{
                    self.target=nil
                    tab=target.access==nil ? "Notes":"Received"
                    tick+=1
                },invite:{selection in
                    self.target=nil
                    scope=selection
                    tab="Invite"
                }).id(target.id)
            } else {
                Section {
                    Picker("Sharing",selection:$tab) {
                        ForEach(["Received","Sent","Notes","Invite"],id:\.self){Text($0)}
                    }.pickerStyle(.segmented)
                    if !result.isEmpty {Text(result).foregroundStyle(.secondary)}
                }.onChange(of:tab){result=""}
                switch tab {
                case "Notes":
                    ForEach(account.spaces) {s in
                        Section(s.display(in:account.spaces)) {
                            ForEach(account.notes.filter{$0.space==s.id}) {n in
                                Button(n.title.noteTitle) {target=SharedTarget(space:s.id,note:n.id)}
                            }
                            Button("Share project",systemImage:"person.badge.plus") {
                                scope=SharedTarget(space:s.id);tab="Invite"
                            }
                        }
                    }
                    if account.notes.isEmpty {Text("Save a note to attach feedback.")}
                case "Invite":
                    ShareForm(desk:desk,account:account,start:scope) {
                        scope=nil;tab="Sent";tick+=1;desk.message="Invitation sent inside Carry."
                    }
                default:
                    if tab=="Received" {
                        if let address=list?.address {
                            Section {
                                Text(address).font(.callout.monospaced()).textSelection(.enabled).privacySensitive()
                                Button("Copy sharing address",systemImage:"doc.on.doc") {
                                    UIPasteboard.general.setItems([["public.utf8-plain-text":address]],options:[.localOnly:true])
                                    result="Address copied."
                                }
                            } header:{Text("My sharing address")} footer:{
                                Text("Give this to someone you know. Invitations require your acceptance.")
                            }
                        }
                        ForEach(desk.proposals) {p in
                            Section("Unsent paragraph · Revision "+String(p.base)) {
                                Text(p.text).textSelection(.enabled).privacySensitive()
                                Text("Keep your own wording if access ended. Sending rechecks permission.").font(.footnote)
                                Button("Send saved edit") {Task {_=await desk.sendProposal(p)}}.disabled(desk.busy)
                                Button("Discard draft",role:.destructive) {desk.keepProposal(p,remove:true)}
                            }
                        }
                    }
                    if let list {
                        if (tab=="Sent" ? issued:received).isEmpty {Text("No invitations here.")}
                        ForEach(list.invitations.filter{$0.issued==(tab=="Sent")}) {i in
                            InvitationRow(desk:desk,item:i,open:{
                                target=SharedTarget(space:i.space,note:i.note,access:i.access)
                            },reload:{tick+=1}).id(i.id+String(i.version)+i.state)
                        }
                    }
                    Section {Button("Refresh invitations",systemImage:"arrow.clockwise"){tick+=1}}
                }
            }
        }
        .onAppear {
            if !booted {
                booted=true
                if feedback,let n=desk.book.current {target=SharedTarget(space:n.space,note:n.id)}
            }
        }
        .task(id:String(tick)+(target?.id ?? "")+String(scene == .active)) {
            guard target==nil,scene == .active else {return}
            while !Task.isCancelled {
                let r=await desk.readShared(ShareCall(action:"sharing",owner:account.owner))
                guard !Task.isCancelled else {return}
                list=r?.sharing
                try? await Task.sleep(for:.seconds(8))
            }
        }
    }
}
private struct InvitationRow:View {
    let desk:Desk
    let item:Invitation
    let open,reload:()->Void
    @State private var confirm=""
    @State private var role=""
    private var transfer:Bool {item.role=="transfer"}
    var body:some View {
        Section {
            if let title=item.summary {Text(title).font(.headline)}
            Text((item.issued ? "To ":"From ")+item.address).font(.footnote.monospaced()).textSelection(.enabled).privacySensitive()
            if item.active {
                Text(shareDescription(item.role))
                if let counts=item.counts {
                    Text("\(counts["notes"] ?? 0) notes · \(counts["files"] ?? 0) files · \(counts["threads"] ?? 0) earlier discussions")
                }
                ForEach(shareFlags,id:\.0) {key,name in
                    if item.permissions?[key]==true {Label(name,systemImage:"checkmark")}
                }
                Text("Expires "+item.expires.asDate.formatted()).font(.footnote)
                if confirm.isEmpty {
                    if item.issued {
                        if item.state=="joined" {
                            Picker("Role",selection:$role) {ForEach(shareRoles,id:\.self) {Text($0.capitalized).tag($0)}}
                                .onAppear{role=item.role}
                            if !role.isEmpty && role != item.role {Button("Change role"){confirm="Change role"}}
                            Button("Remove access",role:.destructive){confirm="Remove access"}
                        } else {Button("Withdraw invitation",role:.destructive){confirm="Withdraw invitation"}}
                    } else if item.state=="joined" {
                        Button("Open shared work",action:open)
                        Button("Leave",role:.destructive){confirm="Leave"}
                    } else {
                        let verb=transfer ? "Take ownership":"Accept"
                        Button(verb){confirm=verb}
                        Button("Decline"){confirm="Decline"}
                    }
                } else {
                    if transfer && confirm=="Take ownership" {Text("Other people will lose access. You will be responsible for this project.")}
                    Button("Confirm "+confirm.lowercased()) {Task {await submit()}}
                    Button("Cancel"){confirm=""}
                }
            }
        } header:{Text(item.role.capitalized+" · "+item.state.capitalized)}
        .disabled(desk.busy)
    }
    private func submit() async {
        var c:SectionBlock=["access":.object(item.access)]
        switch confirm {
        case "Change role":c["kind"] = .string("role");c["role"] = .string(role)
        case "Remove access","Withdraw invitation":c["kind"] = .string("withdraw")
        case "Leave":c["kind"] = .string("leave")
        default:
            c["kind"] = .string("respond")
            c["choice"] = .string(confirm=="Decline" ? "decline":transfer ? "takeOwnership":"accept")
        }
        if await desk.collaborate(c) {confirm="";reload()}
    }
}
