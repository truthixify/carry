import SwiftUI

extension Preparation {
    func taskRequest(in account:Account,note:String?)->SectionBlock? {
        guard state=="finished",choice=="keep",task==nil,
              let plan,plan.source.file==file,plan.source.revision==revision,
              account.library?.schedule?.taskCreation==true,
              account.library?.schedule?.jobs.contains(where:{$0.id==id && $0.space==space && $0.version==version && $0.task==nil})==true,
              account.spaces.contains(where:{$0.id==space}),
              note==nil || account.notes.contains(where:{$0.id==note && $0.space==space}) else {return nil}
        return command("makeTask").setting("note",note.map(Value.string))
    }

    func linkRequest(for id:String,in account:Account)->SectionBlock? {
        guard task==nil,linkedSource==nil,state=="finished",choice=="keep",let plan,
              mode=="workspace",provider=="box",followRevision==true,previousRevision != nil,
              plan.source.file==file,plan.source.revision==revision,account.identity=="workos",
              let policy=account.library?.schedule,policy.taskLink==true,
              policy.jobs.contains(where:{$0.id==self.id && $0.version==version && $0.space==space && $0.task==nil}),
              let project=account.spaces.first(where:{$0.id==space}),
              let existing=project.details.tasks.first(where:{$0.id==id}),!existing.done,
              existing.note==nil || account.notes.contains(where:{$0.id==existing.note && $0.space==space}),
              let citation=existing.source,citation.file==file,citation.revision==revision else {return nil}
        var request=command("linkTask")
        request["cursor"] = .string(account.cursor)
        request["task"] = .string(id)
        request["source"] = .object(citation.fields)
        return request
    }

    func scheduledDraft(in account:Account,zone:TimeZone,now:Date=Date())->AgendaDraft? {
        guard state=="finished",choice=="keep",let plan,let task,
              let project=account.spaces.first(where:{$0.id==space}),
              let related=project.details.tasks.first(where:{$0.id==task}),
              let citation=related.source,citation==(linkedSource ?? plan.source),!related.done,
              citation.file==file,citation.revision==revision,
              related.note==nil || account.notes.contains(where:{$0.id==related.note && $0.space==space}) else {return nil}
        var draft=AgendaDraft(space:space,day:AgendaStamp(now,zone:zone).day,zone:zone,task:related,now:now)
        draft.confirmedSource=citation
        if account.library?.schedule?.deadlineChoice==true,related.due==nil,
           let day=plan.deadline,Calendar.civil.fromDay(day) != nil,TimeZone(identifier:self.zone) != nil {
            draft.deadlineSource=plan.source
            draft.suggestedDeadline=AgendaStamp(day:day,zone:self.zone)
            draft.dateProof=SessionDateProof(job:id,version:version)
        }
        draft.value.minutes=minutes
        draft.value.estimate=minutes
        draft.value.goal=outcome
        return draft
    }
}

// Reviewing a revised task never changes its deadline. Only offer a
// day-for-day change on an already linked, saved, all-day task.
struct RevisedSessionDeadline:Equatable {
    let owner,space,title,previous,day,zone:String
    let source:SourceSpot
    let reminders:[String]
    let command:SectionBlock
    let fits:Bool
    init?(_ job:Preparation,in book:Notebook) {
        guard let account=book.account,account.identity=="workos",
              let policy=account.library?.schedule,policy.deadlineRevision==true,
              job.mode=="workspace",job.provider=="box",job.state=="finished",job.choice=="keep",
              job.followRevision==true,job.previousRevision != nil,
              let task=job.task,let link=job.linkedSource,let plan=job.plan,let date=plan.deadline,
              policy.jobs.contains(where:{$0.id==job.id && $0.version==job.version && $0.task==task}),
              let project=account.spaces.first(where:{$0.id==job.space}),
              let target=project.details.tasks.first(where:{$0.id==task}),!target.done,target.source==link,
              plan.source.file==job.file,plan.source.revision==job.revision,
              !book.agenda.queue.contains(where:{$0.projected.id==task}),
              let entry=account.library?.calendar?.first(where:{$0.id==task && $0.space==job.space}),
              !entry.repeating,entry.exceptions.isEmpty,let item=entry.occurrence(0,in:.current),
              item.state == .open,item.value.kind == .task,!item.value.private,item.value.source==nil,
              item.value.title==target.title,item.value.note==target.note,
              let due=item.value.due,due.minute==nil,due.late==nil,due.zone==job.zone,
              target.due==due.day,date != due.day,
              let end=AgendaStamp(day:date,zone:job.zone).instant(deadline:true) else {return nil}
        owner=account.owner;space=job.space;title=target.title
        previous=due.day;day=date;zone=job.zone;source=plan.source
        reminders=item.value.reminderOffsets
        fits=item.end<=end && (item.value.available?.instant() ?? .distantPast)<end
        command=job.command("reviseDeadline")
            .setting("cursor",.string(account.cursor)).setting("task",.string(task))
            .setting("calendarVersion",.int(entry.version)).setting("source",.object(source.fields))
            .setting("previous",.string(previous)).setting("day",.string(day))
    }
}

private struct DeadlineChoice:View {
    @Bindable var desk:Desk
    let job:Preparation
    let change:RevisedSessionDeadline
    @State private var pending:RevisedSessionDeadline?
    private var active:Bool {
        !desk.offline && desk.stored && !desk.busy && !desk.locked &&
        desk.session?.owner==change.owner && RevisedSessionDeadline(job,in:desk.book)==change
    }
    var body:some View {
        NavigationLink {
            PassageScreen(desk:desk,space:change.space,source:change.source)
        } label:{
            VStack(alignment:.leading,spacing:4) {
                Label("Revised deadline in Box",systemImage:"calendar")
                Text(change.previous+" → "+change.day+" · "+change.zone).font(.footnote)
            }
        }.disabled(!active).accessibilityIdentifier("session.revisedDeadline")
        if change.fits {
            Button("Review deadline change") {pending=change}
                .disabled(!active)
                .confirmationDialog("Change the saved deadline?",isPresented:Binding(
                    get:{pending != nil},set:{if !$0 {pending=nil}}),titleVisibility:.visible,presenting:pending){reviewed in
                    if reviewed==change,active {
                        Button("Use "+reviewed.day) {
                            guard reviewed==change,active else {return}
                            desk.changePreparation(reviewed.command)
                        }
                    }
                } message:{reviewed in
                    if reviewed==change,active {
                        let timing=reviewed.reminders.isEmpty ? "No reminders are set." :
                            "Reminders move with the deadline.\n"+reviewed.reminders.joined(separator:"\n")
                        Text("\(reviewed.title)\n\(reviewed.previous) → \(reviewed.day) · \(reviewed.zone)\n\nThe start time stays the same. \(timing)")
                    } else {Text("The task or brief changed. Check it again.")}
                }
        } else {
            Text("The scheduled work no longer fits before this deadline. Review the time in Calendar.").font(.footnote)
            Button("Open calendar"){desk.panel = .calendar}
        }
    }
}

private struct LinkSessionTask:View {
    @Bindable var desk:Desk
    let owner:String
    let task:ProjectTask
    let job:Preparation
    let command:SectionBlock
    @State private var pending:SectionBlock?

    private var active:Bool {
        guard let account=desk.account,account.owner==owner,!desk.locked,!desk.busy,!desk.offline else {return false}
        return job.linkRequest(for:task.id,in:account)==command
    }
    var body:some View {
        Button {pending=command} label:{
            VStack(alignment:.leading,spacing:4) {
                Label("Link existing task",systemImage:"link")
                Text(verbatim:task.title).foregroundStyle(.primary)
            }
        }.accessibilityIdentifier("Link existing task "+task.title)
        .disabled(!active)
        .confirmationDialog("Use this task for the plan?",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),
                            titleVisibility:.visible,presenting:pending){reviewed in
            if active,command==reviewed {
                Button("Link this task") {
                    guard active,command==reviewed else {return}
                    desk.changePreparation(reviewed)
                }
            }
        } message:{reviewed in
            if active,command==reviewed {
                Text("\(task.title)\n\nThe task keeps its passage, dates, reminders and note. You can schedule it separately.")
            } else {Text("This task or plan changed. Check it again before linking.")}
        }
    }
}

struct KeptSessionTask:View {
    @Bindable var desk:Desk
    let job:Preparation
    @State private var note=""
    var body:some View {
        if let account=desk.account,let project=account.spaces.first(where:{$0.id==job.space}) {
            Section {
                if let id=job.task {
                    if let task=project.details.tasks.first(where:{$0.id==id}) {
                        Label(task.title,systemImage:task.done ? "checkmark.circle.fill":"circle")
                        if let note=desk.book.note(task.note),note.space==project.id {
                            Button(note.title.noteTitle,systemImage:"doc.text"){desk.select(note.id);desk.panel=nil}
                            if !task.done,note.blocks.contains(where:{$0.kind=="text" && !$0.bodyText.isEmpty}),
                               desk.book.draft(note.id)==nil {
                                Button("Voice answers for this note",systemImage:"waveform"){
                                    desk.showVoice(note:note.id,space:project.id)
                                }
                            }
                        }
                        if task.source != (job.linkedSource ?? job.plan?.source) {
                            Text("The task now points to a different passage.")
                        } else if !task.done {
                            if let source=job.linkedSource {
                                NavigationLink("Open linked task passage") {
                                    PassageScreen(desk:desk,space:job.space,source:source)
                                }.disabled(desk.offline)
                            }
                            scheduled(task,account:account)
                        }
                    } else {Text("This task is no longer in the project.")}
                } else {
                    ForEach(project.details.tasks) {existing in
                        if let command=job.linkRequest(for:existing.id,in:account) {
                            LinkSessionTask(desk:desk,owner:account.owner,task:existing,job:job,command:command)
                        }
                    }
                    Text(job.outcome).font(.headline)
                    let choices=account.notes.filter{$0.space==project.id}
                    if !choices.isEmpty {
                        Picker("Related note",selection:$note) {
                            Text("None").tag("")
                            ForEach(choices) {item in Text(item.title.noteTitle).tag(item.id)}
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("Related note")
                        .accessibilityValue(Text(verbatim:choices.first(where:{$0.id==note})?.title.noteTitle ?? String(localized:"None")))
                    }
                    let command=job.taskRequest(in:account,note:note.isEmpty ? nil:note)
                    Button("Add project task",systemImage:"plus.circle") {
                        if let command {desk.changePreparation(command)}
                    }.disabled(command==nil || desk.busy || desk.offline)
                }
            } header:{
                Text("Project task")
            } footer:{
                if job.task==nil {
                    Text("Links the task to this passage. You choose the date and time separately.")
                }
            }
        }
    }

    @ViewBuilder private func scheduled(_ task:ProjectTask,account:Account)->some View {
        if let event=desk.book.events.first(where:{$0.space==job.space && $0.id==task.id && $0.removed != true}) {
            if let item=event.occurrence(0,in:.current),item.canFocus,item.value.kind == .task {
                let waiting=desk.book.agenda.queue.filter{$0.projected.id==item.entry && $0.projected.space==job.space}
                if !waiting.isEmpty {
                    if waiting.contains(where:{$0.problem != nil || $0.device != account.device}) {
                        Button("Review calendar change"){desk.panel = .sync}
                    } else {
                        Text("Schedule saved here · Waiting to sync").font(.footnote)
                    }
                } else {
                    Text("Schedule saved to workspace").font(.footnote).foregroundStyle(.secondary)
                }
                LabeledContent("Start",value:item.value.start.display(in:.current))
                if let due=item.value.due {
                    LabeledContent("Due",value:due.display(in:.current))
                        .accessibilityIdentifier("session.deadline")
                    if due.timeZone != .current {
                        Text("Deadline zone · "+due.zone).font(.caption).foregroundStyle(.secondary)
                    }
                    if let change=RevisedSessionDeadline(job,in:desk.book) {
                        DeadlineChoice(desk:desk,job:job,change:change)
                    }
                }
                if !item.value.reminders.isEmpty {
                    SessionReminders(desk:desk,item:item)
                }
                Button("Open in Focus",systemImage:"timer"){desk.showFocus(item)}
                    .disabled(desk.busy || desk.book.timer != nil || desk.book.heldFocus != nil)
                if desk.book.timer != nil {Text("Finish the current timer before starting another.")}
            } else {Button("Open calendar"){desk.panel = .calendar}}
        } else if let next=job.scheduledDraft(in:account,zone:.current) {
            // Present once in the session’s existing navigation stack.
            // A sheet on a Form section can present from multiple rows.
            NavigationLink {
                AgendaEditor(desk:desk,draft:next,zone:.current).navigationBarBackButtonHidden()
            } label:{
                Label("Schedule task",systemImage:"calendar.badge.plus")
            }.disabled(desk.busy)
        }
    }
}

private struct SessionReminders:View {
    @Bindable var desk:Desk
    let item:AgendaOccurrence
    var body:some View {
        TimelineView(.periodic(from:.now,by:60)){clock in
            let plan=AlertPlan(desk.book,now:clock.date)
            let journal=desk.book.alertJournal
            VStack(alignment:.leading,spacing:10) {
                ForEach(Set(item.value.reminders).sorted(by:>),id:\.self){lead in
                    let offset=item.value.reminderOffset(lead)
                    VStack(alignment:.leading,spacing:4) {
                        LabeledContent("Saved reminder",value:offset)
                            .accessibilityIdentifier("session.reminder")
                            .accessibilityValue(Text(verbatim:offset))
                        Text(plan.reminderStatus(item,lead:lead,journal:journal))
                            .font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("session.delivery."+String(lead))
                    }
                }
            }
        }
        NavigationLink {
            AlertDeviceView(desk:desk)
        } label:{
            Label("Reminders on this "+desk.label,systemImage:"bell")
        }.accessibilityIdentifier("session.reminder.settings")
        let prefs=desk.book.alerts.prefs
        let family:AlertFamily=item.reminderOrigin == .deadline ? .deadline:.task
        let mode=prefs.mode(family,item.space)
        if mode == .muted || mode == .inbox || (!prefs.devices.isEmpty && !prefs.devices.contains(desk.book.focusDevice)) {
            NavigationLink("Delivery preferences") {AlertSettingsView(desk:desk)}
        }
    }
}

extension Notebook {
    func focusSource(_ item:AgendaOccurrence)->SourceSpot? {
        guard !item.value.private,
              let id=item.value.kind == .task ? item.entry:item.value.task,
              let project=account?.spaces.first(where:{$0.id==item.space}),
              let task=project.details.tasks.first(where:{$0.id==id}),
              task.note==nil || note(task.note)?.space==item.space else {return nil}
        return task.source
    }
}

struct FocusPassage:View {
    @Bindable var desk:Desk
    let space:String
    let source:SourceSpot?
    var body:some View {
        if let source,let account=desk.account,account.spaces.contains(where:{$0.id==space}) {
            NavigationLink("Open task passage") {
                PassageScreen(desk:desk,space:space,source:source)
            }.disabled(desk.offline || desk.locked)
        }
    }
}
