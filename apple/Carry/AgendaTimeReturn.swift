import SwiftUI

// A later edit may have replaced the server's previous revision. Restore the
// old start on the current occurrence while retaining the new reminder leads,
// duration and deadline. A split still uses the paired undo operation.
struct AgendaTimeReturn:Identifiable,Equatable {
    let item:AgendaOccurrence
    let decision:DayDecision
    let owner:String
    let device:String?
    let zone:TimeZone
    let basis:[String:Int]
    let change:AgendaCommand
    let target:Date
    let overlap:Bool
    let outsideAvailability:Bool
    let missesDeadline:Bool
    var id:String {decision.id}
    var permitted:Bool {!outsideAvailability && !missesDeadline}
    var changedLeads:Bool {
        guard let original=decision.reminderLeads else {return false}
        return Set(original) != Set(item.value.reminders)
    }

    init?(_ item:AgendaOccurrence,in book:Notebook,zone:TimeZone) {
        guard let record=book.agenda.planHistory?.last(where:{
            $0.entry==item.entry && $0.index==item.index && $0.after != nil
        }),record.space==item.space,record.answer == .moved,record.followUp==nil,
              record.operation != nil,record.restoredFrom==nil,record.after==item.value.start,
              record.before != record.after,record.before.minute != nil,
              let target=record.before.instant(),AgendaOpenings.supports(item,in:book),
              !book.agenda.queue.contains(where:{$0.projected.id==item.entry}),
              let series=book.events.first(where:{$0.id==item.entry && $0.space==record.space}),
              series.last != record.operation,series.version>record.version,
              !series.repeating || record.original==item.original,
              series.occurrence(item.index,in:zone)==item else {return nil}
        var draft=AgendaDraft(series,item,scope:.once)
        draft.value.start=record.before
        guard draft.value.problem==nil else {return nil}
        self.item=item
        self.decision=record
        self.target=target
        self.zone=zone
        owner=book.owner
        device=book.account?.device
        basis=book.calendarBasis
        change=draft.command
        overlap=change.wouldOverlap(in:book,zone:zone,originalEntry:item.entry)
        outsideAvailability=draft.value.available?.instant().map{target<$0} ?? false
        let end=draft.value.end(from:target,in:zone)
        missesDeadline=draft.value.due?.instant(deadline:true).map{end>$0} ?? false
    }

    var reminders:[Date] {
        let base=item.value.due?.instant(deadline:true,adjustGap:true) ?? target
        return Set(item.value.reminders).sorted(by:>).map{base.addingTimeInterval(-Double($0)*60)}
    }

    func current(in book:Notebook)->Bool {
        book.owner==owner && book.account?.device==device &&
        AgendaTimeReturn(item,in:book,zone:zone)==self
    }

    func apply(to book:inout Notebook,acceptOverlap:Bool=false,now:Date=Date())throws {
        guard current(in:book),permitted,!overlap || acceptOverlap else {
            throw CarryIssue.service("changed","Your calendar changed. Check the new times before accepting.")
        }
        let saved=try book.schedule(change,now:now,checkingSchedule:true)
        let result=DayDecision(entry:item.entry,space:item.space,day:decision.day,index:item.index,version:item.version,
            before:item.value.start,after:decision.before,answer:.moved,at:now,operation:saved.last,
            original:item.original,reminderLeads:item.value.reminders,restoredFrom:decision.id)
        book.agenda.planHistory=Array(((book.agenda.planHistory ?? [])+[result]).suffix(200))
    }
}

struct ReviewTimeReturn:View {
    @Bindable var desk:Desk
    let preview:AgendaTimeReturn
    let moved:(Date)->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var acceptOverlap=false
    @State private var issue=""
    private var current:Bool {
        !desk.locked && desk.session?.expired != true && preview.current(in:desk.book)
    }
    private var value:AgendaValue {preview.item.value}
    private var zone:TimeZone {preview.zone}

    var body:some View {
        NavigationStack {
            Group {
                if phase != .active {PrivacyCover()}
                else if current {review}
                else {ContentUnavailableView("This time has changed. Reopen the calendar to check it.",systemImage:"calendar.badge.exclamationmark")}
            }
            .navigationTitle("Review original time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {Button("Cancel"){dismiss()}.keyboardShortcut(.cancelAction)}
                ToolbarItem(placement:.confirmationAction) {
                    Button("Restore time"){apply()}.keyboardShortcut(.defaultAction)
                        .disabled(!current || !preview.permitted || (preview.overlap && !acceptOverlap) ||
                                  !desk.stored || desk.busy || phase != .active)
                }
            }
            .alert("Check this entry",isPresented:Binding(get:{!issue.isEmpty},set:{if !$0 {issue=""}})){
                Button("OK",role:.cancel){}
            } message:{Text(issue)}
        }
    }

    private var review:some View {
        List {
            Section {
                Text(value.title).font(.headline)
                LabeledContent("Current time",value:value.start.display(in:zone))
                LabeledContent("Original time",value:preview.decision.before.display(in:zone))
                if let due=value.due {LabeledContent("Deadline",value:due.display(in:zone))}
            } footer:{
                Text("Only the start changes. Keep the current duration, deadline and reminders.")
            }
            if !preview.permitted {
                Section {
                    if preview.missesDeadline {Label("The original time now runs past the deadline.",systemImage:"exclamationmark.triangle")}
                    if preview.outsideAvailability {Label("The original time starts before you’re available.",systemImage:"exclamationmark.triangle")}
                    Text("Edit this date to choose a new time.")
                }
            } else if preview.overlap {
                Section {
                    Toggle("Allow this overlap",isOn:$acceptOverlap)
                } header:{Text("Time overlap")} footer:{Text("Another commitment occupies the original time. It will stay in place.")}
            }
            Section {
                if preview.changedLeads {Text("You changed the reminders after this move. Your new settings will be kept.")}
                if preview.reminders.isEmpty {Text("No reminders")}
                else {
                    if value.due != nil {Text("Reminders stay tied to the deadline.")}
                    else {Text("Reminders move with the new start.")}
                    ForEach(preview.reminders,id:\.self){time in
                        Label(AgendaStamp(time,zone:zone).display(in:zone),systemImage:"bell")
                    }
                }
            } header:{Text("Reminder times")} footer:{Text(zone.identifier)}
        }
        .scrollContentBackground(.hidden).background(Color.shelf)
    }

    private func apply() {
        guard current,phase == .active,!desk.busy else {return}
        guard desk.changeAgenda({book in try preview.apply(to:&book,acceptOverlap:acceptOverlap)}) else {
            issue=desk.message.isEmpty ? String(localized:"This time has changed. Reopen the calendar to check it."):desk.message
            return
        }
        moved(preview.target)
        dismiss()
        if desk.session != nil {Task {await desk.refresh(quiet:true)}}
    }
}
