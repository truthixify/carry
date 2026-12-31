import SwiftUI

private func stamp(_ time:Int64,zone:String?=nil)->String {
    let date=Date(timeIntervalSince1970:Double(time)/1000)
    var format=Date.FormatStyle(date:.abbreviated,time:.shortened)
    if let zone,let tz=TimeZone(identifier:zone) {format.timeZone=tz}
    return date.formatted(format)
}

struct SessionRow:View {
    @Bindable var desk:Desk
    let job:Preparation
    var showTime=true
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            if let a=desk.account,let s=a.spaces.first(where:{$0.id==job.space}) {
                Text(s.display(in:a.spaces)).font(.caption).foregroundStyle(.secondary)
            }
            Text(job.outcome).font(.headline)
            Text("\(job.label) · \(job.minutes) minutes").font(.subheadline)
            if let before=job.previousRevision {
                Label("Box changed · v\(before) → v\(job.revision)",systemImage:"doc.badge.clock")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if showTime,let time=job.checkedBoxAt {
                Label("Box checked · \(stamp(time))",systemImage:"checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if showTime,job.state=="waiting" {
                Label("Requested for \(stamp(job.next ?? job.runAt))",systemImage:"clock")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
struct SessionPanel:View {
    @Bindable var desk:Desk
    let account:Account
    let policy:PreparationPolicy
    @State private var new=false
    @State private var replacement:SessionRenewal?
    var body:some View {
        if let id=desk.sessionJob {
            Button("All sessions",systemImage:"chevron.left") {new=false;replacement=nil;desk.sessions()}
            if let replacement,replacement.job==id {
                Button("Back to previous request") {self.replacement=nil}.disabled(desk.busy)
                if SessionRenewal(id,account:account)==replacement {
                    SessionForm(desk:desk,account:account,policy:policy,replacement:replacement,completed:{self.replacement=nil}).id(replacement.target.meta.id)
                } else {Text("The file or scheduling permission changed. Check the previous request again.")}
            } else if let job=policy.jobs.first(where:{$0.id==id}) {
                SessionDetails(desk:desk,policy:policy,job:job) {replacement=$0}.id(id)
            } else {Text("This session is unavailable. Check your project.")}
        } else if policy.available && (new || desk.sessionBrief != nil) {
            Button("All sessions",systemImage:"chevron.left") {new=false;desk.sessions()}
            SessionForm(desk:desk,account:account,policy:policy)
        } else {
            if let until=policy.until,let limit=policy.ceilingCents,policy.mode != nil {
                Section {
                    Text("\(policy.label) · Scheduling \(policy.enabled ? "on":"off")").font(.headline)
                    Text("Available through \(stamp(until)) · \(limit)¢ \(policy.mode=="workspace" ? "service":"worker") limit").font(.caption)
                    if policy.enabled {
                        Button("New session",systemImage:"plus") {new=true}
                    }
                    Button(policy.enabled ? "Turn off scheduling":"Enable scheduling") {
                        desk.changePreparation(policy.permission)
                    }.disabled(desk.busy || desk.offline)
                } footer:{
                    Text(policy.enabled ? "Turning off scheduling stops pending work. You can still review prepared sessions.":
                            "Allow Carry to prepare a session from a brief you select, even after you close the app.")
                }
            } else {Text("The worker window ended. Your notes and previous sessions remain available.")}
            if !policy.jobs.isEmpty {
                Section("Sessions") {
                    ForEach(policy.jobs) {job in
                        Button {desk.sessions(job:job.id)} label:{SessionRow(desk:desk,job:job)}
                            .accessibilityIdentifier("Session "+job.outcome)
                    }
                }
            }
        }
        if desk.offline {Text("Reconnect to change a request or check a plan.")}
        Button("Refresh sessions",systemImage:"arrow.clockwise"){Task {await desk.refresh()}}.disabled(desk.busy)
    }
}
private struct SessionForm:View {
    @Bindable var desk:Desk
    let account:Account
    let policy:PreparationPolicy
    var replacement:SessionRenewal?
    var completed:(()->Void)?
    @State private var space=""
    @State private var selection=""
    @State private var followFile=""
    @State private var goal=""
    @State private var minutes=30
    @State private var later=false
    @State private var earliest=Date()
    @State private var time=Date().addingTimeInterval(3600)
    @State private var pending:PreparationCall?
    private var files:[FileInfo] {(account.library?.files ?? []).filter{$0.readableBrief}}
    private var choices:[FileInfo] {files.filter{$0.space==space}}
    private var picked:FileInfo? {choices.first{$0.id==selection}}
    private var outcome:String {goal.trimmingCharacters(in:.whitespacesAndNewlines)}
    var body:some View {
        Section("Brief") {
            if let replacement {
                Text(account.spaces.first(where:{$0.id==replacement.target.meta.space})?.title ?? "").font(.caption)
                Text(replacement.target.meta.name+" · v"+replacement.target.meta.revision).font(.headline)
                Text("Review a new request. The previous attempt and its timing stay unchanged.")
            } else {
                briefPicker
            }
        }.onAppear {
            if space.isEmpty {
                let item=replacement?.target.meta ?? files.first{$0.id==desk.sessionBrief}
                space=item?.space ?? desk.space?.id ?? files.first?.space ?? account.spaces.first?.id ?? ""
                selection=item?.id ?? ""
                if let replacement {goal=replacement.goal;minutes=replacement.minutes}
            }
        }
        if policy.mode=="workspace",let item=picked,item.provider=="box" {
            Section {
                Toggle("Use the latest Box revision",isOn:Binding(get:{followFile==item.id},
                    set:{followFile=$0 ? item.id:""}))
            } footer:{
                Text("Check this file once at preparation time. If it changes, keep both revisions and show a revised plan for review.")
            }
        }
        requestFields
    }
    @ViewBuilder private var briefPicker:some View {
            Picker("Project",selection:Binding(get:{space},set:{space=$0;selection="";followFile=""})) {
                ForEach(account.spaces){s in Text(s.display(in:account.spaces)).tag(s.id)}
            }
            if choices.isEmpty {
                Text("Add a brief with readable text to this project.")
                if let p=account.spaces.first(where:{$0.id==space}) {
                    NavigationLink("Files & sources") {Form {SourceList(desk:desk,space:p)}}
                }
            } else {
                Picker("Brief",selection:Binding(get:{selection},set:{selection=$0;followFile=""})) {
                    Text("Choose one file").tag("")
                    ForEach(choices) {item in
                        let same=choices.filter{$0.name==item.name}.count>1
                        Text("\(item.name) · v\(item.revision) · \(item.source)"+(same ? " · "+item.file.prefix(6):"")).tag(item.id)
                    }
                }
                if picked==nil && !selection.isEmpty {Text("Check the latest version of this file.")}
            }
    }
    @ViewBuilder private var requestFields:some View {
        Section {
            TextField("What do you want to finish?",text:$goal,axis:.vertical).lineLimit(1...4).accessibilityIdentifier("Session goal")
            Picker("Session length",selection:$minutes) {
                ForEach(Set([10,15,20,25,30,45,60,90,120,minutes]).sorted(),id:\.self){Text("\($0) minutes").tag($0)}
            }
            Toggle("Prepare later",isOn:$later)
            if later {
                DatePicker("Preparation time",selection:$time,in:earliest...)
                if policy.mode=="workspace" {
                    Button("In one minute") {time=Date().addingTimeInterval(60)}
                }
                Text(TimeZone.current.identifier).font(.caption)
            }
        } footer:{
            if policy.mode=="workspace" {
                Text("Your workspace Sprite uses this brief and goal. You approve any task or date separately.")
                if later {Text("If the Sprite is asleep, work starts after it wakes. This request does not set an alarm.")}
            } else {
                Text("Only the selected revision and your goal go to the \(policy.label). Review any suggested deadline separately. Nothing will be added to a calendar.")
            }
        }
        TimelineView(.periodic(from:.now,by:10)) { clock in
            let timing=policy.timing(for:later ? time:nil,now:clock.date)
            VStack(alignment:.leading,spacing:8) {
                switch timing {
                case .ready:EmptyView()
                case .passed:Text("That time has passed. Choose a later time or turn off Prepare later.")
                case .outsideWindow:
                    if let end=policy.until {
                        Text("Choose a time within 30 days and before \(stamp(end)).")
                    }
                case .unavailable:Text("Scheduling has ended. Refresh sessions to check access.")
                }
                Button(later ? "Schedule preparation":"Request preparation",action:send)
                    .disabled(!timing.canSend || desk.busy || desk.offline || outcome.isEmpty || outcome.utf16.count>160 || picked==nil)
            }
        }
    }
    func send() {
        guard let item=picked,let active=desk.account,active.owner==account.owner,
              active.library?.files?.contains(item)==true,!desk.busy,!desk.offline,
              let current=active.library?.schedule,current.version==policy.version,
              case .ready(let runAt)=current.timing(for:later ? time:nil,now:Date()) else {return}
        if let replacement {
            guard SessionRenewal(replacement.job,account:active)==replacement,replacement.target.meta==item else {return}
        }
        var command:SectionBlock=["kind":.string("schedule"),"space":.string(item.space),"file":.string(item.file),
            "revision":.string(item.revision),"policy":.int(policy.version),"minutes":.int(minutes),
            "zone":.string(TimeZone.current.identifier),"outcome":.string(outcome),
            "runAt":.int(Int(runAt))]
        if policy.mode=="workspace",item.provider=="box",followFile==item.id {
            command["followRevision"] = .bool(true)
        }
        let call=pending?.command==command ? pending!:PreparationCall(owner:account.owner,command:command)
        pending=call
        Task {
            if let job=await desk.projectCall(call)?.receipt?.preparation {
                if replacement != nil {completed?()}
                desk.sessions(job:job)
            }
        }
    }
}

private struct SessionDetails:View {
    @Bindable var desk:Desk
    let policy:PreparationPolicy
    let job:Preparation
    let replace:(SessionRenewal)->Void
    @Environment(\.scenePhase) private var phase
    @State private var checked=""
    @State private var result:FoundPassage?
    @State private var retry=0
    var key:String {(desk.account?.cursor ?? "")+"-\(retry)-"+(phase == .active && !desk.offline ? "a":"i")}
    var file:FileInfo? {desk.account?.library?.files?.first{$0.file==job.file && $0.space==job.space}}
    @ViewBuilder private var recovery:some View {
        if let account=desk.account,let space=account.spaces.first(where:{$0.id==job.space}) {
            Section("Check the brief") {
                if let link=account.library?.box?.first(where:{$0.space==job.space && $0.file==job.file}),
                   let connection=link.id,link.status != "revoked" {
                    Button("Refresh Box source",systemImage:"arrow.clockwise") {
                        let command:SectionBlock=["kind":.string("refresh"),"connection":.string(connection)]
                        let call=BoxCall(action:"box",owner:account.owner,space:space.id,operation:newID(),command:command)
                        Task {_=await desk.projectCall(call)}
                    }.disabled(desk.busy || desk.offline)
                    Text(link.statusText ?? "").font(.footnote)
                }
                if let file,let target=EvidenceFile(file,space:space.id,in:account) {
                    if file.revision != job.revision {
                        Text("Current revision · v\(file.revision)")
                        NavigationLink("Compare revisions") {
                            CompareSources(desk:desk,target:target,revision:job.revision)
                        }.disabled(desk.offline)
                        if let renewal=SessionRenewal(job.id,account:account) {
                            Button("Review new request") {replace(renewal)}.disabled(desk.offline || desk.busy)
                        }
                    }
                    NavigationLink("Open current brief") {
                        SourceReader(desk:desk,space:space,file:file.file,initial:file.revision,digest:file.digest)
                    }.disabled(desk.offline)
                } else {
                    NavigationLink("Files & sources") {Form {SourceList(desk:desk,space:space)}}
                }
            }
        }
    }
    var body:some View {
        Section {
            SessionRow(desk:desk,job:job,showTime:false)
            // The keep receipt describes that single decision. A linked
            // task may have been scheduled or moved on another device since.
            if job.state=="finished",job.choice=="keep",let id=job.task {
                Text("Kept the session plan.")
                if let project=desk.account?.spaces.first(where:{$0.id==job.space}),
                   let work=project.details.tasks.first(where:{$0.id==id}),!work.done,
                   let source=work.source,source==(job.linkedSource ?? job.plan?.source),let day=work.due,
                   !desk.book.agenda.queue.contains(where:{$0.projected.id==id && $0.projected.space==job.space}) {
                    Label("Saved deadline · \(day)",systemImage:"calendar")
                        .accessibilityIdentifier("session.savedDeadline")
                }
            } else {
                Text(job.progress)
            }
            if job.state=="finished" {
                Button("Return to review") {desk.changePreparation(job.command("review",choice:"reopen"))}
                    .disabled(desk.busy || desk.offline)
            }
            Text("\(file?.name ?? "File unavailable") · v\(job.revision)").font(.headline)
            Text("\(file?.source ?? "Check access") · \(job.workerLabel)")
            Text("Requested on \(job.requestedBy) · \(stamp(job.scheduledAt))")
            Text("Preparation · \(stamp(job.runAt,zone:job.zone)) (\(job.zone))")
            if let next=job.next,next != job.runAt {Text("Next attempt · \(stamp(next))")}
            if let end=job.checkedBoxAt {
                Label("Box checked · Prepared \(stamp(end))",systemImage:"checkmark.circle")
                    .accessibilityIdentifier("session.checkedBox")
            } else if let end=job.completedAt {Text("Prepared · \(stamp(end))")}
            if job.state=="waiting",job.mode=="workspace" {
                TimelineView(.periodic(from:.now,by:30)) { clock in
                    if clock.date.alertMS>=job.expires {
                        Text("The request window has ended. Refresh sessions to check the final result.")
                    } else if clock.date.alertMS >= (job.next ?? job.runAt) {
                        Text("No result received yet. Refresh sessions to check again. A sleeping Sprite must wake before it can run this check.")
                    }
                }.font(.footnote)
            }
        }.font(.callout)
        if job.state=="blocked" {recovery}
        if let prior=job.previousRevision,let account=desk.account,let file,file.revision==job.revision,
           let project=account.spaces.first(where:{$0.id==job.space}),
           let target=EvidenceFile(file,space:job.space,in:account) {
            Section {
                NavigationLink("Compare revisions") {
                    CompareSources(desk:desk,target:target,revision:prior,session:job.id)
                }.disabled(desk.offline)
                ForEach(project.details.tasks.filter{!$0.done && $0.source?.file==job.file && $0.source?.revision==prior}) {task in
                    if let passage=task.source {
                        NavigationLink {
                            PassageScreen(desk:desk,space:job.space,source:passage)
                        } label:{
                            VStack(alignment:.leading) {
                                Text(task.title)
                                Text("Check this task against the new brief · v\(prior)").font(.caption)
                            }
                        }.disabled(desk.offline)
                    }
                }
                ForEach(project.details.tasks.filter{!$0.done && $0.id != job.task && $0.source?.file==job.file && $0.source?.revision==job.revision}) {task in
                    if let passage=task.source {
                        NavigationLink {
                            PassageScreen(desk:desk,space:job.space,source:passage)
                        } label:{
                            VStack(alignment:.leading) {
                                Text(task.title)
                                Text("Cites the revised brief").font(.caption).foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("Open revised task "+task.title).disabled(desk.offline)
                    }
                }
            } header:{Text("What changed")} footer:{
                if policy.deadlineRevision==true,job.plan?.deadline != nil {
                    Text("Compare revisions to review each affected task. Updating a task keeps its date and reminders. Keep the plan and link the task to review a new deadline separately.")
                } else if policy.taskRevision==true {
                    Text("Compare revisions to review tasks that cite changed passages. Each task needs your approval. Dates and reminders stay as they are.")
                } else {
                    Text("Your previous notes, tasks and dates are unchanged. Compare the brief before accepting the plan.")
                }
            }
        }
        if let plan=job.plan {
            if checked==key,let result,result.state=="current",result.access=="project",phase == .active,!desk.offline {
                Section("From the brief") {
                    Text(plan.deadline.map{"Suggested deadline · "+$0} ?? "Confirm the deadline").font(.headline)
                    Text(plan.caution ?? plan.reason)
                    PassageCard(desk:desk,space:job.space,passage:result,controls:false)
                    NavigationLink("Open source passage") {PassageScreen(desk:desk,space:job.space,source:plan.source)}
                    if let anchor=ProjectMemoryAnchor(job:job,in:desk.book) {
                        NavigationLink("Find project context") {
                            ProjectMemoryView(desk:desk,anchor:anchor).navigationTitle("Project context")
                        }
                    }
                }
                Section("Your session") {
                    ForEach(plan.steps.indices,id:\.self){i in
                        let step=plan.steps[i]
                        Text("\(step.minutes) min · \(step.instruction)")
                    }
                    if job.state=="review" {
                        Button("Keep plan") {desk.changePreparation(job.command("review",choice:"keep"))}
                        Button("Dismiss plan") {desk.changePreparation(job.command("review",choice:"dismiss"))}
                    }
                }.disabled(desk.busy)
                if job.state=="finished",job.choice=="keep",policy.taskCreation==true || job.task != nil {
                    KeptSessionTask(desk:desk,job:job)
                }
            } else if checked==key || desk.offline {
                Button("Check source access") {retry+=1;Task {await desk.refresh()}}
            } else {
                ProgressView("Checking source access…").task(id:key) {
                    guard let source=job.plan?.source,let owner=desk.account?.owner,phase == .active,!desk.offline else {return}
                    let current=key
                    let call=PlaceCall(action:"passage",owner:owner,space:job.space,source:source)
                    let value=await desk.readBound(call)?.passage
                    guard current==key,!Task.isCancelled else {return}
                    result=value;checked=current
                }
            }
        }
        if job.state=="running" || job.state=="waiting" || job.retryable==true {
            Section {
                if job.retryable==true {
                    Button("Retry preparation") {desk.changePreparation(job.command("retry",policy:policy.version))}
                        .disabled(!policy.available || policy.mode != job.mode || policy.ceilingCents != job.ceilingCents)
                }
                Button("Cancel preparation",role:.destructive) {desk.changePreparation(job.command("cancel"))}
            }.disabled(desk.offline || desk.busy)
        }
        DisclosureGroup("Activity & usage · \(job.attempts.count)") {
            Text("One brief and a proposed plan. Request expires \(stamp(job.expires)).")
            if job.mode=="workspace" {
                Text("This limit covers the workspace Sprite, including earlier use. It is shared across requests.")
            } else {
                Text(job.mode=="private" ? "The cap covers the whole worker. Final charges come from the provider.":"Simulations have no provider charge.")
            }
            ForEach(job.attempts) {a in
                VStack(alignment:.leading,spacing:5) {
                    Text("\(stamp(a.started)) · \(a.state)").bold()
                    if let t=a.contact {Text("Contact · \(stamp(t))")}
                    if let t=a.checkpointAt {Text("Saved · \(stamp(t))")}
                    if let t=a.ended {Text("Ended · \(stamp(t))")}
                    if job.mode=="private" {
                        if let meter=a.meter {
                            let from=meter.start.map{$0.formatted()+"¢ → "} ?? ""
                            Text("Worker estimate · \(from)\(meter.end.formatted())¢ · \(stamp(meter.observedAt)). Usage can post later.")
                        } else {Text("No worker cost reading for this attempt.")}
                    }
                    if let issue=a.message {Text(issue)}
                    if a.resumed==true { Text("Resumed from saved work") }
                    Text(a.cpuMs.map{"\($0) ms CPU"} ?? "CPU time unknown")
                    Text("\(a.inputBytes+a.outputBytes) B payload · \(a.storageBytes) B checkpoint")
                    Text("\(a.reads) connector checks · \(a.ceilingCents)¢ \(job.mode=="workspace" ? "service":"worker") limit")
                }.font(.callout)
            }
        }
    }
}
