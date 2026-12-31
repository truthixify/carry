import SwiftUI

struct NextAlertLink:View {
    @Bindable var desk:Desk
    var body:some View {
        TimelineView(.periodic(from:.now,by:60)){_ in
            let plan=AlertPlan(desk.book)
            if plan.prefs.center {
                Button {desk.showAlerts()} label:{
                    HStack {
                        Image(systemName:"bell").frame(width:36)
                        VStack(alignment:.leading) {
                            Text("Notifications").font(.headline)
                            if let next=plan.next {
                                Text(next.title+" · "+next.time.formatted(.relative(presentation:.named))).lineLimit(2)
                                    .foregroundStyle(.secondary).font(.callout)
                            }
                        }
                        Spacer()
                        if plan.unread>0 {Text(String(plan.unread)).bold().padding(7).foregroundStyle(Color.white).background(Color.pine,in:Capsule())}
                        Image(systemName:"chevron.right").foregroundStyle(.secondary)
                    }.padding(.vertical,5).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("Today notifications")
            }
        }
    }
}

struct AlertCenterView:View {
    @Bindable var desk:Desk
    @State private var category:AlertFamily?
    @State private var space=""
    @State private var filter="Inbox"
    @State private var choosingSchedule=false
    @State private var editing:AlertEdit?
    @State private var cancelling:AlertSchedule?
    @State private var resolving:PendingAlert?
    var body:some View {
        TimelineView(.periodic(from:.now,by:45)){_ in
            let plan=AlertPlan(desk.book)
            List {
                if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
                if let id=desk.alertSelection {
                    Button("All notifications",systemImage:"chevron.left"){desk.alertSelection=nil}
                    if let selected=plan.events.first(where:{$0.id==id}) {
                        AlertDetails(desk:desk,event:selected,plan:plan,edit:{editing=$0})
                    } else {
                        Text("This occurrence changed or is no longer available.")
                    }
                } else {
                    if !desk.selectedAlertGroup.isEmpty {
                        let members=plan.events.filter{desk.selectedAlertGroup.contains($0.ref) && !$0.ended && !$0.archived && $0.expiry>plan.now}
                        Button("All notifications"){desk.selectedAlertGroup=[]}
                        if members.isEmpty {Text("No updates left in this group.")}
                        group("Updates in this group",members)
                    } else {
                        settings
                        previousRequests(plan)
                        upcomingGroups(plan)
                    }
                    if let warning=desk.book.alertJournal.warning {Text(warning)}
                    pending
                    if desk.selectedAlertGroup.isEmpty {schedules(plan);inbox(plan)}
                }
            }.id(desk.alertSelection)
        }.sheet(item:$editing){AlertScheduleEditor(desk:desk,edit:$0)}
            .confirmationDialog("Cancel this whole schedule?",isPresented:Binding(get:{cancelling != nil},set:{if !$0 {cancelling=nil}}),titleVisibility:.visible,presenting:cancelling){rule in
                Button("Cancel entire schedule",role:.destructive){desk.alertChange(.init(kind:.cancel,base:rule.version,id:rule.id))}
            } message:{_ in Text("An offline device may still ring until it receives this change.")}
    }
    @ViewBuilder private func previousRequests(_ plan:AlertPlan)->some View {
        if let account=desk.account {
            let reports=plan.olderRequests(desk.book.alerts)
            if !reports.isEmpty {
                Section {
                    ForEach(reports){spot in
                        if let device=account.devices.first(where:{$0.id==spot.id}) {
                            VStack(alignment:.leading,spacing:5){
                                Label(device.label,systemImage:"exclamationmark.triangle").font(.headline)
                                LabeledContent("Unmatched requests",value:String(spot.count))
                                LabeledContent("Next reported time",value:spot.next.formatted())
                                LabeledContent("Last check",value:spot.checked.formatted()).foregroundStyle(.secondary)
                            }.font(.callout).accessibilityElement(children:.combine)
                                .accessibilityIdentifier("delivery.previous."+spot.id)
                        }
                    }
                } header:{Text("Check other devices")} footer:{
                    Text("These devices reported reminders that no longer match this view. They may still ring. Open Carry on each device to refresh its schedule.")
                }
            }
        }
    }
    @ViewBuilder private func upcomingGroups(_ plan:AlertPlan)->some View {
        let grouped=plan.batches.filter{$0.members.count>1}
        if !grouped.isEmpty {
            Section("Upcoming groups") {
                ForEach(grouped,id:\.first.id){batch in
                    Button(batch.label+" · "+batch.time.formatted()){desk.showAlerts(group:Set(batch.refs))}
                }
            }
        }
    }
    private var settings:some View {
        Section {
            NavigationLink {AlertDeviceView(desk:desk)} label:{Label("On this "+desk.label,systemImage:"bell.badge")}
            NavigationLink {AlertSettingsView(desk:desk)} label:{Label("Delivery preferences",systemImage:"slider.horizontal.3")}
            NavigationLink("Device history"){AlertActivity(desk:desk)}
        }
    }
    @ViewBuilder private var pending:some View {
        let journal=desk.book.alertJournal
        if !journal.queue.isEmpty {
            Section {
                ForEach(journal.queue.filter{$0.problem != nil || $0.device != desk.book.focusDevice}){change in
                    let command=change.call.command
                    DisclosureGroup(change.problem ?? "Saved in a previous sign-in") {
                        if let draft=command.spec {
                            Text("Here · "+draft.title+" · "+draft.day+" · "+String(draft.minute/60)+":"+String(format:"%02d",draft.minute%60))
                            if let rule=desk.book.alerts.schedules.first(where:{$0.id==command.id}),
                               let saved=rule.spec(on:draft.day) ?? rule.segments.last {
                                Text("Workspace · "+saved.title+" · "+saved.day+" · "+String(saved.minute/60)+":"+String(format:"%02d",saved.minute%60))
                            }
                            Button("Keep both as separate schedules"){
                                let copy=AlertChange(kind:.schedule,base:0,id:newID(),spec:draft,future:false)
                                if desk.alertChange(copy) {discard(change)}
                            }
                        }
                        if change.problem==nil {
                            Button("Resume delivery"){
                                desk.changeBook {book in
                                    if let i=book.alertJournal.queue.firstIndex(of:change) {
                                        book.alertJournal.queue[i].device=book.focusDevice
                                    }
                                }
                                Task {await desk.refresh()}
                            }
                        }
                        Button("Keep workspace version",role:.destructive){resolving=change}
                    }
                }
                Button("Sync \(journal.queue.count) saved changes"){Task {await desk.refresh()}}.disabled(desk.busy)
                    .accessibilityIdentifier("delivery.pending")
            } header:{Text("Waiting on this device")}
                .confirmationDialog("Discard this local change?",isPresented:Binding(get:{resolving != nil},set:{if !$0 {resolving=nil}}),presenting:resolving){pending in
                    Button("Keep workspace version",role:.destructive){discard(pending)}
                }
        }
    }
    private func discard(_ entry:PendingAlert) {
        desk.changeBook{$0.alertJournal.queue.removeAll{$0.id==entry.id}}
    }
    private func schedules(_ plan:AlertPlan)->some View {
        Section("Schedules") {
            DisclosureGroup(isExpanded:$choosingSchedule) {
                ForEach(AlertSpec.Kind.allCases,id:\.self){kind in
                    Button {
                        choosingSchedule=false
                        editing=AlertEdit(kind)
                    } label:{
                        Label(desk.book.region.label(kind.title),systemImage:kind.family.icon)
                    }
                }
            } label:{Label("New schedule",systemImage:"plus")}
            ForEach(desk.book.alerts.schedules.filter{$0.cancelled != true}){rule in
                if let spec=rule.segments.last {
                    let next=plan.events.first{$0.ref.origin == .schedule && $0.ref.id==rule.id && !$0.ended && $0.time>plan.now}
                    DisclosureGroup {
                        if let next {
                            Text(next.detail)
                            Text(plan.explanations[next.id] ?? "")
                            Button("Check this occurrence"){desk.showAlerts(next.id)}
                            Button("Skip next"){desk.handleAlerts(.skip,refs:[next.ref])}
                            if let single=AlertEdit(rule,ref:next.ref,single:true),let future=AlertEdit(rule,ref:next.ref,single:false) {
                                Button("Edit this date"){editing=single}
                                Button("Edit from this date"){editing=future}
                            }
                        } else {Text("No upcoming date in the current window.")}
                        Button("Edit schedule"){editing=AlertEdit(spec.kind,original:rule)}
                        Button("Cancel schedule",role:.destructive){cancelling=rule}
                    } label:{
                        VStack(alignment:.leading){
                            Label(next?.title ?? spec.title,systemImage:(next?.alarm ?? spec.alarm) ? "alarm":spec.kind.family.icon)
                            if let next {Text(next.time.formatted()).font(.footnote).foregroundStyle(.secondary)}
                        }
                    }.accessibilityIdentifier("schedule.row."+rule.id)
                }
            }
        }
    }
    @ViewBuilder private func inbox(_ plan:AlertPlan)->some View {
        let events=plan.events.filter{e in
            if let category,e.family != category {return false}
            if !space.isEmpty && e.space != space {return false}
            if filter=="Archive" {return e.archived}
            if e.archived || plan.prefs.mode(e.family,e.space) == .muted {return false}
            if filter=="Unread" {return !e.read && e.due(plan.now)}
            return true
        }
        let now=plan.now
        let cal=Calendar.agenda(plan.zone)
        let courses=plan.courses(events)
        let grouped=Set(courses.flatMap{$0.entries.map(\.id)})
        let standalone=events.filter{!grouped.contains($0.id)}
        let action=standalone.filter{$0.needed && $0.due(now)}
        let other=standalone.filter{!($0.needed && $0.due(now))}
        Section {
            Picker("Filter",selection:$filter) {
                ForEach(["Inbox","Unread","Archive"],id:\.self){Text($0)}
            }.pickerStyle(.segmented)
            Picker("Category",selection:$category){
                Text("All").tag(nil as AlertFamily?)
                ForEach(AlertFamily.allCases){kind in Text(kind.title).tag(Optional(kind))}
            }
            if let account=desk.account {
                Picker("Project",selection:$space) {
                    Text("All projects").tag("")
                    ForEach(account.spaces){project in Text(project.title).tag(project.id)}
                }
            }
            let unread=events.filter{!$0.read && $0.due(now)}.map(\.ref)
            Button("Mark all read"){desk.handleAlerts(.read,refs:unread)}.disabled(unread.isEmpty)
        } header:{Text("\(plan.unread) unread")}
        if !courses.isEmpty {
            Section("Study by project"){
                ForEach(courses){course in
                    let title=desk.account?.spaces.first{$0.id==course.id}?.title ?? "Project"
                    let due=course.entries.filter{$0.due(now)}.count
                    Button{desk.showAlerts(group:Set(course.entries.map(\.ref)))}label:{
                        VStack(alignment:.leading,spacing:3){
                            Text(title)
                            Text("\(due) due · \(course.entries.count) updates").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        group("Needs action",action.reversed().map{$0})
        group("Today",other.filter{cal.isDate($0.time,inSameDayAs:now)})
        group("Earlier",other.filter{$0.time<cal.startOfDay(for:now)}.reversed().map{$0})
        group("Upcoming",other.filter{$0.time>now && !cal.isDate($0.time,inSameDayAs:now)})
        if events.isEmpty {ContentUnavailableView("No alerts here",systemImage:"bell")}
    }
    @ViewBuilder private func group(_ title:String,_ events:[AlertOccurrence])->some View {
        if !events.isEmpty {
            Section(title) {
                ForEach(events){entry in
                    Button {
                        if !entry.read && entry.time<=Date() {desk.handleAlerts(.read,refs:[entry.ref])}
                        desk.showAlerts(entry.id)
                    } label:{
                        HStack(alignment:.top,spacing:12) {
                            Image(systemName:entry.family.icon).frame(width:25)
                            VStack(alignment:.leading,spacing:4) {
                                Text(entry.title).font(.headline).foregroundStyle(.primary)
                                Text(entry.time.formatted()+" · "+entry.detail).lineLimit(3).font(.footnote).foregroundStyle(.secondary)
                                if entry.ended {Text("No longer active").font(.caption)}
                            }
                            Spacer()
                            if !entry.read && entry.due(Date()) {Circle().frame(width:7,height:7).accessibilityLabel("Unread")}
                        }
                    }
                }
            }
        }
    }
}

private struct AlertActivity:View {
    @Bindable var desk:Desk
    var body:some View {
        List {
            if desk.book.alertJournal.trace.isEmpty {ContentUnavailableView("No device activity yet",systemImage:"clock")}
            ForEach(desk.book.alertJournal.trace){event in
                VStack(alignment:.leading){
                    Text(event.status)
                    Text(event.at.asDate.formatted()).font(.footnote)
                    if let at=event.planned {Text("Planned "+at.asDate.formatted()).foregroundStyle(.secondary)}
                }
            }
        }.navigationTitle("Device history")
    }
}
