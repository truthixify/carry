import SwiftUI

struct MovePreview:View {
    @Bindable var desk:Desk
    let turn:AskTurn
    @State private var plan:TomorrowPlan
    @State private var confirming:DayOffer?
    @State private var moves:[DayDecision]=[]
    @State private var waiting=false
    init(desk:Desk,turn:AskTurn) {
        self.desk=desk;self.turn=turn
        _plan=State(initialValue:TomorrowPlan(desk.book,scope:turn.scope,zone:turn.zone,now:turn.at))
    }
    var body:some View {
        summary
        if plan.valid(in:desk.book,at:Date()) {
            ForEach(plan.offers){o in offer(o)}
        }
        if !moves.isEmpty {
            Section("Your choices") {ForEach(moves){m in status(m)}}
        }
        finish
    }
    private var summary:some View {
        Section {
            Text(plan.day+" · "+plan.zone.identifier).font(.headline)
            AskReply("{count} existing commitments stay in place. You choose each move. Recurring work uses the latest unfinished occurrence in the past month.",in:desk.book.region,count:plan.busy)
            if !plan.valid(in:desk.book,at:Date()) {
                AskReply("Your calendar or context changed. Review a fresh plan first.",in:desk.book.region)
                Button("Update plan"){plan=TomorrowPlan(desk.book,scope:turn.scope,zone:AgendaSelection(desk.book).zone)}
            } else if plan.offers.isEmpty {AskReply("No unfinished scheduled work is eligible to move.",in:desk.book.region)}
            if !plan.unscheduled.isEmpty {
                AskReply("{count} open tasks need a duration in Calendar before they can be placed.",in:desk.book.region,count:plan.unscheduled.count)
            }
            Button("Review calendar"){desk.panel = .calendar}
        } header:{Text("Move to tomorrow")} footer:{
            Text("Applies to your calendar only. Reconnect before accepting. Deadlines stay unchanged and existing reminders follow the task.")
        }
    }
    private func offer(_ o:DayOffer)->some View {
        Section {
            Text(o.item.value.title).font(.headline)
            Text("From "+o.item.value.start.display(in:plan.zone))
            if let slot=o.slots.first {Text("To "+slot.text(in:plan.zone)+" · \(slot.minutes) min")}
            if let due=o.item.value.due {Text("Due "+due.display(in:plan.zone))}
            if o.influence.preference != nil {Text("Uses your chosen study length.")}
            if let previous=o.observed {Text("Length based on a \(previous.minutes)-minute session.")}
            AskReply(o.reason,in:desk.book.region).font(.callout).foregroundStyle(.secondary)
            if !o.slots.isEmpty {
                Button("Review this move"){confirming=o}.disabled(desk.offline || waiting || desk.busy)
            }
        }
    }
    private var finish:some View {
        Section {
            Button("Leave remaining work in place",role:.cancel){desk.conversation?.visible=nil}
        }
        .confirmationDialog("Move this item to tomorrow?",isPresented:Binding(get:{confirming != nil},set:{if !$0 {confirming=nil}}),
                            titleVisibility:.visible,presenting:confirming){offer in
            Button("Move this item"){accept(offer)}
        } message:{offer in
            let window=offer.slots.first?.text(in:plan.zone) ?? ""
            Text(verbatim:[offer.item.value.title,plan.day,window].joined(separator:" · "))
        }
    }
    private func accept(_ o:DayOffer) {
        guard !waiting,!desk.offline,!desk.busy else {return}
        let approved=plan
        waiting=true
        Task {
            defer {waiting=false}
            await desk.refresh()
            guard !desk.offline,desk.panel == .ask,desk.conversation?.visible==turn.id,
                  desk.conversation?.usable(desk.book)==true,!Task.isCancelled else {return}
            var decision:DayDecision?
            guard desk.changeAgenda({b in decision=try approved.move(o.id,in:&b)}),let decision else {return}
            moves.append(decision)
            desk.recordOutcome(turn,"Saved a move on this device. Check Calendar for confirmation.")
            await desk.refresh()
            if desk.account?.library?.activity.contains(where:{$0.id==decision.operation})==true {
                desk.recordOutcome(turn,"Move confirmed. Review it in the project’s Activity tab.")
            }
        }
    }
    @ViewBuilder private func status(_ d:DayDecision)->some View {
        if let s=desk.book.events.first(where:{$0.id==d.entry}),let p=s.occurrence(d.index,in:plan.zone) {
            Text(p.value.title+" · "+(d.after?.display(in:plan.zone) ?? ""))
            if let queued=desk.book.agenda.queue.first(where:{$0.id==d.operation}) {
                Text(queued.problem ?? "Saved here · awaiting confirmation")
                Button("Review sync"){desk.panel = .sync}
            } else if let hit=desk.account?.library?.activity.first(where:{$0.id==d.operation}) {
                NavigationLink("Open activity"){MoveActivity(desk:desk,event:hit,entry:s.id)}
                if s.last==d.operation,s.version==d.version+1 {
                    Button("Undo this move"){Task {await desk.undoCalendar(s)}}.disabled(desk.offline || desk.busy || waiting)
                } else {Text("A later calendar change is in place.")}
            } else {Text("Check the latest calendar before continuing.")}
        }
    }
}
struct MoveActivity:View {
    @Bindable var desk:Desk
    let event:ActivityEvent
    let entry:String
    @State private var confirm=false
    var body:some View {
        Form {
            if !desk.message.isEmpty {Notice(desk:desk)}
            Section {
                Text(event.label).font(.headline)
                Text(event.by+" · "+event.at.asDate.formatted())
                if let series=desk.book.events.first(where:{$0.id==entry && $0.space==event.space && $0.removed != true}),
                   let v=series.segments.first?.value,!v.private {
                    Text(v.title)
                    let zone=AgendaSelection(desk.book).zone
                    if let one=series.occurrence(event.calendarIndex ?? 0,in:zone) {
                        Text("Current start · "+one.value.start.display(in:zone))
                        Button("Open in calendar"){
                            if desk.changeBook({b in
                                b.agenda.day=Calendar.agenda(zone).dayKey(one.when)
                                b.agenda.layout=AgendaLayout.day.rawValue;b.agenda.selectedProject=event.space
                            }) {desk.alertAgendaID=one.id;desk.panel = .calendar}
                        }
                    }
                    if event.calendarVersion==series.version,series.last==event.id,
                       !desk.book.agenda.queue.contains(where:{$0.projected.id==entry}) {
                        Button("Undo calendar change"){confirm=true}.disabled(desk.busy || desk.offline)
                            .confirmationDialog("Restore the preceding version?",isPresented:$confirm) {
                                Button("Undo change"){Task {await desk.undoCalendar(series)}}
                            }
                    } else {Text("This entry has no current undo. Check the latest calendar.")}
                } else {Text("This calendar item is unavailable.")}
            }
        }.navigationTitle("Activity")
    }
}
