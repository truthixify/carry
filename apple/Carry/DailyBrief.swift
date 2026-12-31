import Foundation

// Briefs are projections of the current calendar, never a stored copy of
// a task or a title. Recheck both eligibility and open work on every visit.
struct DailyBrief {
    let day:String
    let zone:TimeZone
    let open:[AgendaOccurrence]
    let completed,skipped:Int
    let commitments:[AgendaOccurrence]
    let firstSession:DayOffer?
    let shortage:Int
    let warnings:[DeadlineRisk]
    let lastUpdate:Date?
    let offline:Bool

    struct DeadlineRisk:Identifiable {
        let task:AgendaOccurrence
        let due:Date
        let overdue:Bool
        var id:String {task.id}
    }

    init(_ book:Notebook,event:AlertOccurrence,spec:AlertSpec,now:Date=Date(),local:TimeZone = .current,offline:Bool=false) {
        let zone=spec.travels ? local:TimeZone(identifier:spec.zone) ?? local
        self.zone=zone
        self.offline=offline
        lastUpdate=book.account==nil ? nil:book.refreshed
        let calendar=Calendar.agenda(zone)
        day=calendar.dayKey(event.when)
        let asOf=max(now,event.time)
        // Hidden projects and private busy time can block a slot. Never
        // include their details, counts, or next actions in the brief.
        let allowed:Set<String>
        if let account=book.account {allowed=Set(spec.spaces).intersection(account.spaces.map(\.id))}
        else {allowed=[AgendaStore.local]}
        var preferences=book.dayPreferences
        preferences.excluded.formUnion(Set(book.events.map(\.space)).subtracting(allowed))
        let plan=DayPlan(book,day:day,zone:zone,now:asOf,override:preferences)
        let work=plan.review.filter{allowed.contains($0.space) && !$0.value.private && $0.value.kind != .busy}
        completed=work.filter{$0.state == .done}.count
        skipped=work.filter{$0.state == .skipped}.count
        let open=work.filter{$0.state == .open}.sorted{
            if $0.value.priority != $1.value.priority {return $0.value.priority>$1.value.priority}
            let a=$0.value.due?.instant(deadline:true) ?? .distantFuture
            let b=$1.value.due?.instant(deadline:true) ?? .distantFuture
            return (a,$0.when,$0.id)<(b,$1.when,$1.id)
        }
        self.open=open
        commitments=open.filter{$0.value.fixed && $0.end>asOf}.sorted{($0.when,$0.id)<($1.when,$1.id)}
        let offers=plan.offers.filter{offer in open.contains{$0.id==offer.item.id}}
        firstSession=offers.filter{$0.missing==0 && !$0.slots.isEmpty}.min{a,b in
            (a.slots[0].start,a.id)<(b.slots[0].start,b.id)
        }
        shortage=plan.shortage
        warnings=open.compactMap{item -> DeadlineRisk? in
            guard let due=item.value.due?.instant(deadline:true) ?? (item.value.kind == .exam ? item.when:nil) else {return nil}
            let offered=offers.first{$0.id==item.id}
            let required=offered?.desired ?? (item.value.kind == .task ? item.value.estimate:item.value.minutes)
            let earliest=max(asOf,item.value.available?.instant() ?? asOf)
            let tooLittleTime=due.timeIntervalSince(earliest)<Double(required)*60
            let missedSlot=(offered?.missing ?? 0)>0 && due<=plan.interval.end
            guard due<=asOf || (!item.value.fixed && (tooLittleTime || missedSlot)) else {return nil}
            return DeadlineRisk(task:item,due:due,overdue:due<=now)
        }.sorted{($0.due,$0.id)<($1.due,$1.id)}
    }

    static func current(_ book:Notebook,event:AlertOccurrence,now:Date=Date(),local:TimeZone = .current,offline:Bool=false)->DailyBrief? {
        let latest=book.alerts.marks.first{$0.id==event.id}
        guard event.id==event.ref.key(book.owner),!event.ended,event.expiry>now,
              let day=event.ref.scheduleDay,
              let slot=book.alerts.schedules.first(where:{$0.id==event.ref.id})?.slot(on:day),
              slot.version==event.ref.version,[.wake,.morning,.evening].contains(slot.spec.kind),
              slot.spec.stamp(day,local:local).instant(adjustGap:true)==event.when,
              latest?.stopped != true,latest?.snoozed==event.mark?.snoozed else {return nil}
        return DailyBrief(book,event:event,spec:slot.spec,now:now,local:local,offline:offline)
    }

    func nextAction(_ task:AgendaOccurrence)->String? {
        guard open.contains(task) else {return nil}
        for option in [task.progress?.next,task.value.goal] {
            if let text=option?.trimmingCharacters(in:.whitespacesAndNewlines),!text.isEmpty {return text}
        }
        return nil
    }
}
