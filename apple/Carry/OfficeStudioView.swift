import SwiftUI

struct OfficeStudioView:View {
    @Bindable var screen:OfficeScreen
    let room:OfficeRoom
    @State private var control=""
    @State private var remove:OfficeQuestion?
    @State private var preview=false
    @State private var moderation:Moderation?
    private struct Moderation:Identifiable {
        let member:OfficeMember
        let action:String
        var id:String {member.id+action}
    }
    var body:some View {
        Group {
            if let id=screen.selected {
                Button("All questions",systemImage:"chevron.left"){screen.selected=nil}
                if let group=room.groups?.first(where:{$0.id==id}) {
                    OfficeDecisionView(screen:screen,room:room,g:group,remove:$remove).id(group.id)
                } else {Text("This group changed or expired. Review current questions.")}
            } else if preview,let board=room.board {
                Button("Owner controls",systemImage:"chevron.left"){preview=false}
                OfficePreview(board:board)
            } else {
                publication
                if room.state != "revoked" {
                    review
                    options
                }
            }
        }
        .disabled(screen.working || screen.failed)
        .confirmationDialog("Delete this question and any reply from both inboxes?",
            isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}}),presenting:remove){q in
            Button("Delete question",role:.destructive){Task {await screen.run(room.command("remove",fields:["question":.string(q.id)]))}}
        }
    }
    @ViewBuilder private var publication:some View {
        Section {
            Text(room.title).font(.title2.weight(.medium))
            if room.state=="active",let url=OfficeLink.url(room.code) {
                ShareLink(item:url){Label("Share visitor link",systemImage:"square.and.arrow.up")}
                Text("Signed-in Carry visitors can read these facts through "+room.expires.asDate.formatted()+".").font(.footnote)
            }
            if room.board != nil {Button("Preview as a visitor"){preview=true}}
            if room.held==true && room.open>0 {
                Label("Focus in progress · new questions are held until your break.",systemImage:"timer").font(.callout)
            }
        } header:{Text(room.state.capitalized+" · version \(room.edition)")}
    }
    @ViewBuilder private var review:some View {
        let groups=room.groups ?? []
        let open=groups.filter{!$0.waiting.isEmpty}
        let finished=groups.filter{$0.waiting.isEmpty}
        if !open.isEmpty {
            Section("Needs review · \(open.count)"){
                ForEach(open){g in link(g)}
            }
        } else if room.state=="active" {Text("No questions are waiting for a reply.")}
        if !finished.isEmpty {
            DisclosureGroup("Answered or declined · \(finished.count)") {ForEach(finished){g in link(g)}}
        }
        if let list=room.individual,!list.isEmpty {
            DisclosureGroup("Published answers · \(list.count)") {
                ForEach(list.reversed()){q in
                    VStack(alignment:.leading,spacing:6) {
                        Text(room.member(q)?.label ?? "Visitor").font(.subheadline)
                        Text(q.question).font(.headline)
                        if let reply=q.reply {Text(reply)}
                        if let source=q.source {Text(source).font(.footnote)}
                        if q.flag==true {Text("Visitor requested review").foregroundStyle(.orange)}
                        Button("Delete question",role:.destructive){remove=q}
                    }
                }
            }
        }
        if let members=room.members,!members.isEmpty {
            DisclosureGroup("Visitor controls · \(members.count)") {
                ForEach(members){m in
                    Section {
                        Button(m.blocked ? "Unblock":"Block"){moderation=Moderation(member:m,action:m.blocked ? "unblock":"block")}
                        Button(m.muted ? "Unmute questions":"Mute questions"){moderation=Moderation(member:m,action:m.muted ? "unmute":"mute")}
                        Button(m.reported ? "Clear report":"Report for my review"){
                            moderation=Moderation(member:m,action:m.reported ? "clear":"report")
                        }
                    } header:{Text(m.label+(m.reported ? " · Reported":""))}
                }
            }.confirmationDialog("Change access for this visitor?",isPresented:Binding(get:{moderation != nil},set:{if !$0 {moderation=nil}}),
                                  presenting:moderation){change in
                Button(change.action.capitalized+" · "+change.member.label){
                    let input:SectionBlock=["member":.string(change.member.id),"base":.int(change.member.version),"choice":.string(change.action)]
                    Task {await screen.run(room.command("moderate",fields:input))}
                }
            } message:{_ in
                Text("Blocking stops access. Muting holds alerts. Reports stay in this publication. Affected replies need a new approval.")
            }
        }
    }
    private func link(_ g:OfficeGroup)->some View {
        Button{screen.selected=g.id}label:{
            VStack(alignment:.leading,spacing:5) {
                Text(g.questions.first?.question ?? "Review questions").font(.headline)
                Text(g.status+" · \(g.questions.count) questions").font(.subheadline)
                if g.questions.contains(where:{$0.flag==true}) {Text("Visitor requested review")}
            }
        }
    }
    private var options:some View {
        Section("Publication") {
            if let board=room.board {
                Button(room.state=="active" ? "Draft a replacement":"Start a new edition") {
                    if let existing=screen.desk.book.office.publications.first(where:{$0.id==room.id}) {
                        screen.draft=existing
                    } else {
                        var next=board;next.edition=nil
                        if next.expires.asDate.timeIntervalSinceNow<3600 {next.expires=Date().addingTimeInterval(7*86400).alertMS}
                        screen.draft=OfficeDraft(id:room.id,owner:screen.owner,space:room.space,version:room.version,value:next)
                    }
                }
            }
            if room.state=="active" {Button("Pause visitor access"){control="pause"}}
            Button("Withdraw and delete",role:.destructive){control="revoke"}
        }
        .confirmationDialog(control=="pause" ? "Pause this link?":"Withdraw this publication and delete all questions and replies?",
            isPresented:Binding(get:{!control.isEmpty},set:{if !$0 {control=""}}),presenting:control){action in
                Button(action=="pause" ? "Pause link":"Withdraw and delete",role:.destructive) {
                    Task {
                        if await screen.run(room.command(action)),action=="revoke" {
                            screen.desk.changeBook{$0.office.publications.removeAll{$0.id==room.id}}
                        }
                    }
                }
            } message:{action in
                Text(action=="pause" ? "The current link will stop working. A new publication requires a fresh link.":"The link stops working immediately. This action is permanent.")
            }
    }
}
