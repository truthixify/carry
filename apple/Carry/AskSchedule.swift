import Foundation

struct MoveApproval:Codable,Equatable {
    let policy:Int
    let reviewed:Int64
    let zone,day:String
}

struct GapOffer {
    enum Option:Equatable {
        case short(ShortItem),practice(PracticeCard),task(AgendaOccurrence)
        var minutes:Int {
            switch self {
            case .short(let item):return (item.seconds+59)/60
            case .practice(let card):return card.minutes
            case .task(let task):return task.value.estimate
            }
        }
    }
    let meeting:Date?
    let minutes:Int
    let choice:Option?
    let reason:String
    init(_ b:Notebook,scope:AskScope,zone:TimeZone,now:Date=Date(),offline:Bool=false) {
        let cal=Calendar.agenda(zone)
        let end=cal.date(byAdding:.day,value:1,to:cal.startOfDay(for:now)) ?? now
        let items=b.events.agenda(in:DateInterval(start:now,end:end),zone:zone).filter(\.blocksTime)
        guard scope.valid(b,at:now),let appointment=items.filter({e in
            guard e.when>now,e.value.start.minute != nil else {return false}
            return e.value.kind == .class || e.value.kind == .busy || e.value.kind == .exam ||
                (e.value.fixed && e.value.kind != .rest) || (!e.value.private && e.value.title.localizedCaseInsensitiveContains("meeting"))
        }).min(by:{$0.when<$1.when}) else {
            meeting=nil;minutes=0;choice=nil;reason="I couldn’t confirm an upcoming meeting today. Check your calendar or choose a time in Spare Five.";return
        }
        meeting=appointment.when
        let next=items.map(\.when).min() ?? appointment.when
        let buffer=TimeInterval(b.dayPreferences.between*60)
        let stop=min(appointment.when,next).addingTimeInterval(-buffer)
        let available=max(0,Int(stop.timeIntervalSince(now)/60))
        minutes=available
        guard available>0 else {
            choice=nil;reason="Your calendar leaves no open time right now. Your appointments stay in place.";return
        }
        let window="The calendar leaves \(available) minutes before your next commitment, including room for your usual break."
        let request=ShortRequest(minutes:min(available,60),input:.type,selected:scope.spaces,offline:offline)
        if b.spare.active==nil,let first=ShortPlan(request,book:b,note:scope.note,block:scope.block).selected.first {
            choice = .short(first);reason=window+" "+first.reason;return
        }
        if let card=b.practiceCards.filter({c in
            scope.spaces.contains(c.space) && (scope.note==nil || scope.note==c.note) &&
            (scope.block==nil || c.source["block"]?.string==scope.block) && c.next<=now.alertMS &&
            c.minutes<=available && b.waitingLesson(c.id)==nil && (try? c.checkMaterial(b,now:now)) != nil
        }).sorted(by:PracticePlan.priority).first {
            choice = .practice(card);reason=window+" The question and its checks are here. "+card.reason;return
        }
        let done=Set((b.account?.spaces ?? []).flatMap{$0.details.tasks}.filter(\.done).map(\.id))
        let candidates=b.events.filter{scope.block==nil && scope.spaces.contains($0.space)}.compactMap{$0.occurrence(0,in:zone)}.filter{item in
            let v=item.value
            guard item.state == .open,v.kind == .task,!v.private,!v.fixed,v.estimate<=available,
                  let n=b.note(v.note),n.space==item.space,scope.includes(n),b.draft(n.id)==nil,
                  Set(v.needs).isSubset(of:done),v.available?.instant() ?? .distantPast<=now,
                  (v.due?.instant(deadline:true) ?? .distantFuture)>=now.addingTimeInterval(Double(v.estimate*60)) else {return false}
            return v.start.minute==nil && item.when<=now
        }
        if let task=candidates.sorted(by:{$0.value.priority>$1.value.priority}).first {
            choice = .task(task);reason=window+" Its linked note is saved and its prerequisites are complete.";return
        }
        reason=window+" No prepared question or available task fits this gap. Try a shorter item in Spare Five."
        choice=nil
    }
}

struct TomorrowPlan {
    let day:String
    let zone:TimeZone
    let scope:AskScope
    let preferences:DayPreferences
    let made:Date
    let busy:Int
    var offers:[DayOffer]=[]
    var unscheduled:[ProjectTask]=[]
    init(_ b:Notebook,scope:AskScope,zone:TimeZone,now:Date=Date()) {
        self.scope=scope;self.zone=zone;made=now
        let cal=Calendar.agenda(zone),today=cal.startOfDay(for:now)
        let tomorrow=cal.date(byAdding:.day,value:1,to:today) ?? today
        let end=cal.date(byAdding:.day,value:1,to:tomorrow) ?? tomorrow
        let day=cal.dayKey(tomorrow)
        self.day=day
        let prefs=b.dayPreferences
        preferences=prefs
        let window=DayPlan(b,day:day,zone:zone,now:now).interval
        let blocked=b.events.agenda(in:DateInterval(start:tomorrow,end:end),zone:zone).filter(\.blocksTime)
        busy=blocked.count
        guard scope.valid(b,at:now) else {return}
        let previous=cal.date(byAdding:.day,value:-31,to:today) ?? today
        let recent=DateInterval(start:previous,end:tomorrow)
        let tasks=(b.account?.spaces ?? []).flatMap{$0.details.tasks}
        let done=Set(tasks.filter(\.done).map(\.id))
        let basis=b.calendarBasis
        let candidates=b.events.filter{scope.spaces.contains($0.space)}.compactMap{series->AgendaOccurrence? in
            let occurrences=series.repeating ? series.occurrences(in:recent,zone:zone):[series.occurrence(0,in:zone)].compactMap{$0}
            return occurrences.filter{e in
                e.when<tomorrow && prefs.adjustable(e,requested:true) && (scope.note==nil || e.value.note==scope.note)
            }.max{$0.when<$1.when}
        }.sorted{a,b in
            let x=a.value.due?.instant(deadline:true) ?? .distantFuture,y=b.value.due?.instant(deadline:true) ?? .distantFuture
            if x != y {return x<y}
            if a.value.priority != b.value.priority {return a.value.priority>b.value.priority}
            return (a.when,a.id)<(b.when,b.id)
        }
        let spaces=(b.account?.spaces ?? []).filter{scope.spaces.contains($0.id)}
        unscheduled=spaces.flatMap{$0.details.tasks}.filter{!$0.done && basis[$0.id]==nil && (scope.note==nil || $0.note==scope.note)}
        var occupied=blocked.map{WorkSlot($0.when,$0.end)}
        for item in candidates {
            let v=item.value
            let influence=b.lengthForStudy(item)
            let duration=influence.minutes ?? (v.kind == .task ? v.estimate:v.minutes)
            let earliest=max(window.start,v.available?.instant() ?? window.start)
            let deadline=v.due?.instant(deadline:true) ?? .distantFuture
            let last=min(window.end,deadline)
            let free=window.gaps(occupied,buffer:prefs.between).map{$0.clipped(earliest,last)}
            let reason:String
            var slots=[WorkSlot]()
            if blocked.contains(where:{$0.entry==item.entry}) {
                reason="Another occurrence already uses tomorrow. Review the series in Calendar."
            } else if !Set(v.needs).isSubset(of:done) {
                reason="A prerequisite is still open."
            } else if let gap=free.first(where:{$0.minutes>=duration}) {
                let slot=gap.span(duration)
                slots.append(slot);occupied.append(slot)
                reason="Fits in open study time. The deadline and reminder leads stay unchanged."
            } else if deadline<=window.end {
                reason=deadline<=now ? "Already overdue. Choose a new deadline separately.":"This would miss the deadline. The current time stays in place."
            } else {reason="No uninterrupted slot fits within your study hours."}
            offers.append(DayOffer(item:item,basis:basis,desired:duration,influence:influence,slots:slots,reason:reason,missing:slots.isEmpty ? duration:0))
        }
    }
    func valid(in b:Notebook,at now:Date)->Bool {
        guard now>=made,now.timeIntervalSince(made)<900,scope.valid(b,at:now),b.dayPreferences==preferences,
              zone==AgendaSelection(b,now:now).zone,Calendar.agenda(zone).isDate(now,inSameDayAs:made) else {return false}
        return offers.allSatisfy{$0.basis==b.calendarBasis && b.lengthForStudy($0.item)==$0.influence}
    }
    func reviewing(_ b:Notebook,id:String,now:Date=Date())throws->DayOffer {
        guard valid(in:b,at:now),let offer=offers.first(where:{$0.id==id}),!offer.slots.isEmpty,
              let fresh=TomorrowPlan(b,scope:scope,zone:zone,now:now).offers.first(where:{$0.id==id}),
              fresh.slots==offer.slots,offer.item==fresh.item else {throw CarryIssue.service("changed","The plan changed. Review the latest times.")}
        return offer
    }
    @discardableResult func move(_ id:String,in b:inout Notebook,now:Date=Date())throws->DayDecision {
        let offer=try reviewing(b,id:id,now:now)
        let proof=MoveApproval(policy:scope.policy,reviewed:now.alertMS,zone:zone.identifier,day:day)
        try b.recordChoice(offer,day:day,zone:zone,choice:offer.answer,at:now,assistant:proof)
        guard let saved=b.agenda.planHistory?.last,saved.entry==offer.item.entry else {throw CarryIssue.unconfirmed}
        return saved
    }
}
