import SwiftUI

struct OfficeDecisionView:View {
    @Bindable var screen:OfficeScreen
    let room:OfficeRoom
    let g:OfficeGroup
    @Binding var remove:OfficeQuestion?
    @State private var version=0
    @State private var answer=""
    @State private var source:String?
    @State private var selected=Set<String>()
    @State private var confirmation:SectionBlock?
    @State private var delivery:OfficeDelivery?
    private var pending:Set<String> {Set(g.waiting.map(\.id))}
    private var unchanged:Bool {version==g.revision}
    private var whole:Bool {pending==selected}
    private var edited:Bool {answer != (g.answer ?? "") || source != g.source || !whole}
    private var valid:Bool {answer.utf16.count<=1600 && !answer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    private var blocked:Bool {g.waiting.contains{q in selected.contains(q.id) && room.member(q)?.blocked != false}}
    private var active:Bool {room.state=="active" && screen.serverNow<room.expires.asDate}
    var body:some View {
        Section {
            Text(g.status).font(.headline)
            Text("Office hours · "+room.title+" · edition \(room.edition)").font(.subheadline)
            if !unchanged {
                Text("Questions or recipients changed. Check the current set before replying.")
                if edited && !answer.isEmpty {Text(answer).textSelection(.enabled)}
                Button("Review current version"){reset()}
            }
            if let at=g.approved {Text("Approved "+at.asDate.formatted()).font(.footnote)}
        }
        .onAppear {if version==0 {reset()}}
        .sheet(item:$delivery){review in
            OfficeDeliveryReview(screen:screen,review:review,completed:fill)
        }
        Section("Original questions") {
            ForEach(g.questions){q in
                VStack(alignment:.leading,spacing:8){
                    if q.state=="queued" && active {
                        Toggle(isOn:Binding(get:{selected.contains(q.id)},set:{yes in
                            if yes {selected.insert(q.id)} else {selected.remove(q.id)}
                        })){Text(room.member(q)?.label ?? "Visitor")}.disabled(!unchanged)
                    } else {Text(room.member(q)?.label ?? "Visitor").font(.headline)}
                    Text(q.question).textSelection(.enabled)
                    if let reply=q.reply {Text(reply)}
                    Text((q.sent==nil ? "Received ":"\(q.state.capitalized) ")+(q.sent ?? q.at).asDate.formatted())
                        .font(.footnote).foregroundStyle(.secondary)
                    if q.flag==true {Text("Visitor requested review")}
                    if let m=room.member(q),m.blocked || m.muted {Text(m.blocked ? "Blocked":"Muted")}
                    Button("Delete question",role:.destructive){remove=q}.buttonStyle(.borderless)
                }
            }
        }
        if active,!pending.isEmpty,unchanged {
            draft
            actions
        } else if let proposal=g.answer {
            Section("Saved reply"){
                Text(proposal)
                if let fact=room.board?.facts.first(where:{$0.id==g.source}) {Text(fact.source)}
            }
        }
    }
    private var draft:some View {
        Section {
            TextField("Proposed reply",text:$answer,axis:.vertical).lineLimit(3...10)
            Picker("Citation",selection:$source){
                Text("Owner decision").tag(nil as String?)
                ForEach(room.board?.facts ?? []){f in Text(f.source).tag(Optional(f.id))}
            }
            if let fact=room.board?.facts.first(where:{$0.id==source}) {Text(fact.statement).textSelection(.enabled)}
            if blocked {Text("Deselect blocked visitors or review their access.")}
            if answer.utf16.count>1600 {Text("Shorten this reply to 1,600 characters.")}
        } header:{Text("To \(selected.count) selected questions")} footer:{
            Text("Recipients see a private reply in Carry. Changes to the reply, source or recipients require another approval.")
        }
    }
    private var actions:some View {
        Section {
            if edited || g.state=="open" {
                Button(whole ? "Save proposed reply":"Save for selected questions"){
                    submit(room.decision("draft",g,selected,answer:answer,source:source))
                }.disabled(!valid || selected.isEmpty || blocked)
            } else if g.state=="draft" {
                Button("Review for approval"){reviewReply()}.disabled(blocked || !valid || screen.checking)
            } else if g.state=="approved" || g.state=="partial" {
                Button(g.state=="partial" ? "Review undelivered replies":"Review before sending"){
                    reviewReply()
                }.disabled(blocked || !valid || screen.checking)
            }
            if !whole && !selected.isEmpty {
                Button("Split selected questions into a new group"){confirmation=room.decision("split",g,selected)}
            }
            Button("Decline selected requests",role:.destructive){confirmation=room.decision("decline",g,selected)}
                .disabled(selected.isEmpty)
        }
        .confirmationDialog("Confirm this decision",isPresented:Binding(get:{confirmation != nil},set:{if !$0 {confirmation=nil}}),
                            presenting:confirmation){command in
            Button(command.kind.capitalized+" · \(selected.count)",role:command.kind=="decline" ? .destructive:nil){
                if command["revision"]?.integer==g.revision {submit(command)}
            }
        } message:{command in
            let recipients=g.waiting.filter{selected.contains($0.id)}.compactMap{room.member($0)?.label}.joined(separator:", ")
            Text(recipients)
        }
    }
    private func reviewReply() {
        guard unchanged,whole,!edited,valid,!blocked,let candidate=screen.reviewReply(g.id,selected:selected),
              candidate.answer==answer,candidate.source?.id==source,candidate.revision==version else {
            screen.desk.message=String(localized:"The reply or recipients changed. Review this group again.")
            return
        }
        delivery=candidate
    }
    private func submit(_ c:SectionBlock) {
        Task {
            guard await screen.run(c),let room=screen.studio else {return}
            if c.kind=="draft",let chosen=room.groups?.first(where:{Set($0.waiting.map(\.id))==selected}) {
                screen.selected=chosen.id
            }
            if let next=room.groups?.first(where:{$0.id==g.id}) {fill(next)}
        }
    }
    private func reset(){fill(g)}
    private func fill(_ current:OfficeGroup){
        version=current.revision
        selected=Set(current.waiting.map(\.id))
        source=current.source;answer=current.answer ?? ""
    }
}
