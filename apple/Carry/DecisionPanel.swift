import SwiftUI

struct DecisionRow:View {
    let item:Decision
    var body:some View {
        VStack(alignment:.leading,spacing:4) {
            Text(item.title+(item.notice=="unread" ? " · Unread":"")).font(.caption).foregroundStyle(.secondary)
            Text(item.summary).font(.headline)
            Text(item.status).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

struct DecisionPanel:View {
    @Bindable var desk:Desk
    @State private var editing:Note?
    @State private var original:Decision?
    @State private var version:Note?
    private var item:Decision? {desk.decisions.first{$0.id==desk.decisionID}}
    private var sessions:[Preparation] {
        (desk.schedule?.jobs ?? []).filter {($0.state=="review" && desk.decisionFilter=="Review") ||
            ($0.state=="finished" && desk.decisionFilter=="Results")}
    }
    private var visible:[Decision] {desk.decisions.filter{$0.visible(desk.decisionFilter)}}
    var body:some View {
        if let version {
            Button("Back to decision",systemImage:"chevron.left") {self.version=nil}
            Section(version.title.noteTitle+" · Revision "+String(version.revision)) {
                ReadSections(sections:version.blocks.onVisiblePages(version.pages ?? []))
            }
        } else if let editing {
            DecisionComposer(desk:desk,source:editing,previous:original) {self.editing=nil;original=nil}
        } else if let item {
            Button("Back to "+desk.decisionFilter,systemImage:"chevron.left") {desk.decisionID=nil}
            DecisionDetail(desk:desk,item:item,read:{version=$0},edit:{
                original=item;editing=desk.book.note(item.source["note"]?.string)
            }).id(item.id)
        } else if desk.decisionID != nil {
            Text("This decision is no longer available here. Check Archive & Trash.")
            Button("Back to Review") {desk.decisionID=nil}
        } else {
            Section {
                Picker("Filter",selection:$desk.decisionFilter) {
                    ForEach(["Review","Alerts","Archive","Results"],id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
                if desk.decisionFilter=="Review",desk.book.local==nil,let current=desk.book.current {
                    Button("Prepare a proposal",systemImage:"pencil") {editing=current}
                }
            }
            if desk.decisionFilter=="Review",let reviews=desk.account?.reviews,!reviews.isEmpty {
                Section("Competing edits") {
                    ForEach(reviews) {r in Button(r.write.title.noteTitle) {desk.reviewsID=r.id;desk.panel = .review}}
                }
            }
            Section(desk.decisionFilter+" · "+String(visible.count+sessions.count)) {
                ForEach(sessions) {job in
                    Button {desk.sessions(job:job.id)} label:{SessionRow(desk:desk,job:job)}
                        .accessibilityIdentifier("Session "+job.outcome)
                }
                ForEach(visible) {i in
                    Button {desk.decisionID=i.id} label:{
                        VStack(alignment:.leading) {
                            if let a=desk.account,let s=a.spaces.first(where:{$0.id==i.space}) {
                                Text(s.display(in:a.spaces)).font(.caption).foregroundStyle(.secondary)
                            }
                            DecisionRow(item:i)
                        }
                    }.accessibilityIdentifier("Decision "+i.summary)
                }
                if visible.isEmpty && sessions.isEmpty {Text("Nothing here at the moment.").foregroundStyle(.secondary)}
            }
        }
        Button("Refresh decisions",systemImage:"arrow.clockwise") {Task {await desk.refresh()}}
            .disabled(desk.busy || !desk.stored)
    }
}

private struct DecisionDetail:View {
    @Bindable var desk:Desk
    let item:Decision
    let read:(Note)->Void
    let edit:()->Void
    @State private var inspected:Int?
    private var e:SectionBlock {item.effect}
    private var pending:Bool {desk.withdrawals.contains{$0.decision==item.id}}
    private var changed:Bool {inspected != nil && inspected != item.version}

    var body:some View {
        Section {
            Text(item.summary).font(.headline)
            Text(item.status+" · Proposal "+String(item.version)).foregroundStyle(Color.pine)
            reference("Source",item.sourceTitle,item.source)
            if item.evidence==nil && !item.target.isEmpty {reference("Target",item.targetTitle,item.target)}
        } header:{Text(item.title)}
        .onAppear {if inspected==nil {inspected=item.version}}
        if let answer=item.proposal["answer"]?.object {ShortAnswerDetail(desk:desk,item:item,answer:answer)}
        if item.evidence != nil {
            if let claim=desk.account?.library?.claims?.first(where:{$0.decision==item.id}),
               let note=desk.book.note(claim.note) {
                EvidenceResolution(desk:desk,item:item,claim:claim,note:note).id(item.id)
            } else if let seen=item.evidence?["seen"]?.string {Text("Cited revision "+seen)}
        } else {difference}
        Section {
            if let outcome=item.outcome {Text(outcome)}
            if let revision=item.revision,let id=item.target["note"] {
                reference("Result",item.targetTitle,["note":id,"revision":.int(revision)])
            }
            if item.pending {Text(item.authority)}
            if item.canStop && item.evidence==nil {Text("Expires "+item.expiresAt.asDate.formatted()).font(.footnote).foregroundStyle(.secondary)}
            if changed {Button("Review updated proposal") {inspected=item.version}}
            if pending {Text("Withdrawal saved here. Waiting for confirmation. The change may already have been applied elsewhere.")}
        }
        if item.box != nil,item.state=="completed",!changed,!pending {
            BoxReceiptView(desk:desk,proposal:item)
        }
        if item.evidence==nil && !changed && !pending {actions}
        Section("Alert") {
            if item.notice=="unread" {notice("Mark read","read")}
            if item.visible("Alerts") {notice("Dismiss alert","dismissed")}
            else {notice("Return to alerts","read")}
            if item.notice != "archived" {notice("Archive alert","archived")}
        }.disabled(desk.busy || pending || changed)
        Section("Activity") {
            ForEach(item.history.reversed()) {entry in
                VStack(alignment:.leading,spacing:4) {
                    Text(entry.label)
                    Text(entry.by+" · "+entry.at.asDate.formatted()+" · Proposal "+String(entry.version))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var difference:some View {
        switch e.kind {
        case "edit":
            Section(e["field"] == .string("title") ? "Previous title":"Before") {Text(item.before=="" ? "Empty":item.before ?? "").textSelection(.enabled)}
            Section("Proposed") {Text(e.bodyText.isEmpty ? "Empty paragraph":e.bodyText).textSelection(.enabled)}
        case "warning":
            Section("What to check") {Text(e["detail"]?.string ?? "")}
        case "date":
            Section(item.targetTitle) {Text((e["previous"]?.string ?? "No due date")+" → "+(e["due"]?.string ?? ""))}
        case "outside":
            Section("Destination") {
                Text(item.targetTitle)
                ForEach(e["recipients"]?.array.compactMap(\.string) ?? [],id:\.self){Text($0)}
                Text(e["message"]?.string ?? "")
            }
        default:Text("Open this proposal in a newer version of Carry.")
        }
    }
    private func reference(_ label:String,_ title:String,_ ref:SectionBlock)->some View {
        let revision=ref["revision"]?.integer ?? 0
        return Button(label+" · "+title+" · Revision "+String(revision)) {
            Task {
                let response=await desk.projectCall(Call(action:"revision",owner:item.owner,note:ref["note"]?.string,revision:revision))
                if let value=response?.versionNote,value.space==item.space,desk.decisionID==item.id {read(value)}
            }
        }.disabled(desk.busy)
    }
    private func notice(_ title:String,_ value:String)->some View {
        Button(title) {Task {await desk.decide(item.space,item.command(value,notice:true))}}
    }
    private func choice(_ title:String,_ value:String)->some View {
        Button(title) {Task {await desk.decide(item.space,item.command(value))}}
    }
    @ViewBuilder private var actions:some View {
        if let box=item.box,["approved","applying","unknown"].contains(item.state) {
            let demo=box["sample"] == .bool(true)
            Button(item.state=="approved" ? (demo ? "Create sample copy":"Create Box copy"):"Check destination") {
                Task { _=await desk.projectCall(BoxCall(action:"boxTransfer",owner:item.owner,space:item.space,decision:item.id)) }
            }.disabled(desk.busy || !desk.stored || pending || changed)
        }
        if item.canStop || item.reversible==true {
            Section {
                if item.active && item.previewOnly != true {
                    if e.kind=="warning" {choice(item.proposal["answer"]==nil ? "Acknowledge warning":"Keep answer","acknowledge")}
                    else if ["edit","date","outside"].contains(e.kind) {choice("Approve this version","approve")}
                }
                if item.state=="approved" && ["edit","date"].contains(e.kind) {
                    choice(e.kind=="date" ? "Apply date":"Apply approved edit","apply")
                }
                if item.canStop {
                    if item.proposal["answer"]?.object["support"] != nil {
                        Text("Withdraw this proposal to prepare a different answer or choose a different passage.").font(.footnote)
                    } else if item.box==nil && desk.book.note(item.source["note"]?.string) != nil {
                        Button(item.state=="changed" ? "Review latest version":"Edit proposal",action:edit)
                    }
                    if item.state=="open" {choice("Defer","defer")}
                    if item.active || item.state=="changed" {choice("Reject","reject")}
                    choice("Withdraw","withdraw")
                }
                if item.reversible==true {choice("Undo change","undo")}
            }.disabled(desk.busy || !desk.stored)
        }
    }
}
