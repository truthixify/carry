import SwiftUI

struct AlertDetails:View {
    @Bindable var desk:Desk
    let event:AlertOccurrence
    let plan:AlertPlan
    let edit:(AlertEdit)->Void
    @State private var earlier:EarlierReminder?
    private var rule:AlertSchedule? {desk.book.alerts.schedules.first{$0.id==event.ref.id}}
    private var spec:AlertSpec? {
        guard let day=event.ref.scheduleDay else {return nil}
        return rule?.spec(on:day)
    }
    var body:some View {
        Section(event.family.title) {
            Text(event.title).font(.title3.weight(.medium))
            Text(event.detail).textSelection(.enabled)
            Text(event.time.formatted(date:.long,time:.shortened))
            if let status=plan.explanations[event.id] {Text(status).foregroundStyle(.secondary)}
            let selected=event.devices.isEmpty ? [plan.device]:event.devices
            ForEach(selected,id:\.self){device in
                let here=device==plan.device
                let label=here ? "This "+desk.label:desk.account?.devices.first(where:{$0.id==device})?.label ?? "Unavailable device"
                let report=here ? desk.book.alertJournal.report:desk.book.alerts.windows.first{$0.device==device}
                if let report,let sent=plan.confirmation(event,for:device,report:report) {
                    VStack(alignment:.leading,spacing:4) {
                        LabeledContent(label,value:(sent.alarm ? "Alarm confirmed":"Reminder confirmed")+" · "+sent.at.asDate.formatted())
                        LabeledContent("Last check",value:report.checked.asDate.formatted())
                            .font(.footnote).foregroundStyle(.secondary)
                    }.accessibilityElement(children:.combine)
                        .accessibilityIdentifier(sent.alarm ? "delivery.confirmed.alarm":"delivery.confirmed.reminder")
                } else if !here,!event.ended,event.expiry>plan.now {
                    LabeledContent(label,value:"Awaiting confirmation")
                }
            }
            if selected.contains(where:{$0 != plan.device}) {
                Text("A disconnected device may still ring until it gets your change.").font(.footnote)
            }
        }
        if let result=desk.recordedDecision(event) {
            Section("Recorded decision") {
                Text(result.outcome ?? result.status)
                Button("View result"){desk.openAlert(event)}
            }
        }
        if !event.ended && event.expiry>plan.now {
            if let spec,spec.kind == .morning || spec.kind == .evening {
                BriefSummary(desk:desk,event:event,spec:spec)
            }
            if event.family == .wake,let spec {
                NavigationLink("Open morning plan"){
                    TimelineView(.periodic(from:.now,by:30)){_ in
                        List{BriefSummary(desk:desk,event:event,spec:spec)}
                    }
                }
            }
            Section {
                if event.ref.origin != .schedule {
                    Button("Open in Carry"){desk.openAlert(event)}
                } else if let rule,let spec {
                    if event.time>plan.now,let single=AlertEdit(rule,ref:event.ref,single:true),
                       let future=AlertEdit(rule,ref:event.ref,single:false) {
                        Button("Edit this date"){edit(single)}
                        Button("Edit from this date"){edit(future)}
                    }
                    Button("Edit series"){edit(AlertEdit(spec.kind,original:rule))}
                }
                if let task=desk.eventTask(event.ref) {
                    if task.canFocus {Button("Start focus"){desk.showFocus(task)}}
                    Button("Mark complete"){
                        if desk.scheduleEntries([.mark(.done,task,next:task.progress?.next ?? "")]) {desk.showAlerts()}
                    }
                    if let series=desk.book.events.first(where:{$0.id==task.entry}) {
                        NavigationLink("Change this reminder"){
                            AgendaEditor(desk:desk,draft:AgendaDraft(series,task,scope:series.repeating ? .once:.series),zone:plan.zone)
                        }
                        if event.family == .deadline,let allowed=plan.prefs.nextAllowed(event.when,local:plan.zone),allowed>event.when {
                            Text("This warning falls in quiet hours. Choose an earlier lead. Your deadline stays fixed.")
                            if let choice=plan.beforeQuiet(event,series:series) {
                                Button("Remind me at "+choice.time.formatted()){earlier=choice}
                                    .alert("Change just this reminder?",isPresented:Binding(get:{earlier != nil},set:{if !$0 {earlier=nil}}),presenting:earlier){picked in
                                        Button("Cancel",role:.cancel){}
                                        Button("Use earlier time"){
                                            if desk.scheduleEntries([picked.command]) {desk.showAlerts()}
                                        }
                                    } message:{picked in
                                        Text("New reminder "+picked.time.formatted()+". Deadline stays at "+picked.deadline.formatted()+".")
                                    }
                            }
                        }
                        if !task.value.fixed {
                            NavigationLink("Move this occurrence"){
                                AgendaEditor(desk:desk,draft:AgendaDraft(series,task,scope:.once),zone:plan.zone)
                            }
                        }
                    }
                }
                if event.ref.origin != .timer {
                    if event.time<=plan.now {
                        if event.family == .brief {
                            Button("Postpone \(event.snooze) minutes"){desk.handleAlerts(.snooze,refs:[event.ref])}
                        } else {
                            Button("Snooze \(event.snooze) minutes"){desk.handleAlerts(.snooze,refs:[event.ref])}
                        }
                    }
                    if event.ref.origin == .schedule || event.ref.origin == .local {
                        Button(event.time>plan.now ? "Skip this occurrence":"Stop this occurrence"){
                            let action:AlertAction=event.time>plan.now ? .skip:.stop
                            if desk.handleAlerts(action,refs:[event.ref]) {desk.showAlerts()}
                        }
                    }
                }
            }
        }
        Section {
            Button(event.read ? "Mark unread":"Mark read"){desk.handleAlerts(event.read ? .unread:.read,refs:[event.ref])}
            Button(event.archived ? "Restore to inbox":"Archive"){
                if desk.handleAlerts(event.archived ? .restore:.archive,refs:[event.ref]) {desk.showAlerts()}
            }
            if let space=event.space,desk.account?.spaces.contains(where:{$0.id==space})==true,!plan.prefs.muted.contains(space) {
                Button("Mute project reminders"){
                    var changed=plan.prefs
                    changed.muted.append(space);changed.grouped.removeAll{$0==space}
                    desk.alertChange(.init(kind:.preferences,base:desk.book.alerts.version,value:changed))
                }
            }
        } footer:{Text("Reading or archiving leaves the task and any required decision open.")}
        if let mark=event.mark {
            Section("History"){
                ForEach(mark.history.reversed(),id:\.operation){event in
                    LabeledContent(event.action.capitalized,value:event.at.asDate.formatted())
                }
            }
        }
    }
}

struct BriefSummary:View {
    @Bindable var desk:Desk
    let event:AlertOccurrence
    let spec:AlertSpec
    private func label(_ text:String)->String {desk.book.region.label(text)}

    var body:some View {
        let now=Date()
        if !desk.locked,desk.stored,let brief=DailyBrief.current(desk.book,event:event,now:now,offline:desk.offline) {
            Section(spec.kind == .evening ? "Evening review":"Morning plan") {
                if brief.offline {Label("Offline · saved information only",systemImage:"wifi.slash").foregroundStyle(.secondary)}
                if let synced=brief.lastUpdate {
                    LabeledContent("Workspace as of",value:synced.formatted()).font(.footnote)
                } else {Text("Based on this device’s saved calendar.").font(.footnote)}
                LabeledContent("Brief expires",value:event.expiry.formatted()).font(.footnote).foregroundStyle(.secondary)
                if desk.account != nil {
                    Button("Refresh plan"){Task {await desk.refresh()}}.disabled(desk.busy || desk.offline)
                }
                if spec.kind == .evening {
                    LabeledContent("Completed",value:String(brief.completed))
                        .accessibilityElement(children:.combine).accessibilityLabel("Completed")
                        .accessibilityValue(String(brief.completed)).accessibilityIdentifier("brief.completed")
                    LabeledContent("Skipped",value:String(brief.skipped))
                    LabeledContent("Unfinished",value:String(brief.open.count))
                    ForEach(brief.open){task in
                        item(task,detail:brief.nextAction(task) ?? label("Choose a next step"))
                    }
                } else {
                    if let task=brief.open.first {item(task,caption:"Priority",detail:brief.nextAction(task))}
                    ForEach(brief.commitments.prefix(3)){event in
                        item(event,caption:"Next fixed time",detail:event.clock(in:brief.zone))
                    }
                    if let offer=brief.firstSession {
                        item(offer.item,caption:"Study option",detail:offer.slots.map{$0.text(in:brief.zone)}.joined(separator:" · "))
                    }
                    if brief.open.isEmpty {Text("No open work in this plan.")}
                }
                if brief.shortage>0 {LabeledContent("Minutes still to place",value:String(brief.shortage))}
            }
            if !brief.warnings.isEmpty {
                Section("Deadlines to check"){
                    ForEach(brief.warnings){warning in
                        item(warning.task,caption:warning.overdue ? "Overdue":"Time at risk",detail:warning.due.formatted())
                    }
                }
            }
            Section {
                Button("Open Today"){desk.landing = .today;desk.panel=nil;desk.showLibrary=true;desk.setDocument(false);desk.setWriting(false)}
            }
        } else {Text("This brief is no longer current. Open Today for the latest plan.")}
    }
    private func item(_ task:AgendaOccurrence,caption:String?=nil,detail:String?)->some View {
        Button {
            desk.openBriefEntry(task,from:event)
        } label:{
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    if let caption {Text(label(caption)).font(.caption.weight(.semibold)).foregroundStyle(Color.pine)}
                    Text(task.value.title).foregroundStyle(.primary)
                    if let detail {Text(detail).font(.callout).foregroundStyle(.secondary)}
                }
                Spacer()
                Image(systemName:"chevron.right").font(.footnote).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("brief.entry."+task.id)
    }
}

