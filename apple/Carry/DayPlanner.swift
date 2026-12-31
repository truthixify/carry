import Foundation

struct DayPreferences:Codable,Equatable {
    enum Scope:String,Codable,CaseIterable {
        case ask="Only when I ask",sessions="Study blocks",flexible="All flexible work"
    }
    var begin=8*60
    var finish=18*60
    var between=5
    var excluded:Set<String>=[]
    var learn=false
    var scope:Scope = .flexible
    func includes(_ item:AgendaOccurrence)->Bool {!item.value.private && !excluded.contains(item.space)}
    func adjustable(_ item:AgendaOccurrence,requested:Bool)->Bool {
        guard includes(item),!item.value.fixed,item.state == .open,
              [.task,.session,.routine].contains(item.value.kind) else {return false}
        return requested || scope == .flexible || (scope == .sessions && item.value.kind == .session)
    }
}
struct StudyDuration:Codable,Equatable {
    let space:String
    let entry:String
    let at:Date
    let minutes:Int
}
struct DayDecision:Codable,Identifiable,Equatable {
    enum Answer:String,Codable {case moved,shortened,split,kept,declined}
    var id=newID()
    let entry,space,day:String
    let index,version:Int
    let before:AgendaStamp
    let after:AgendaStamp?
    let answer:Answer
    let at:Date
    var operation:String?
    var followUp:String?
    var original:AgendaStamp?
    var reminderLeads:[Int]?
    var restoredFrom:String?
}

struct WorkSlot:Equatable {
    let start,end:Date
    var minutes:Int {max(0,Int(end.timeIntervalSince(start)/60))}
    init(_ a:Date,_ b:Date){start=a;end=max(a,b)}
    func clipped(_ date:Date,_ limit:Date)->Self {Self(max(start,date),min(end,limit))}
    func span(_ length:Int)->Self {Self(start,start.addingTimeInterval(Double(length*60)))}
    func overlaps(_ other:Self)->Bool {other.start<end && start<other.end}
    func text(in zone:TimeZone)->String {
        start.agendaText(.dateTime.hour().minute(),in:zone)+" – "+end.agendaText(.dateTime.hour().minute(),in:zone)
    }
    func gaps(_ reservations:[WorkSlot],buffer:Int)->[Self] {
        var cursor=start,free:[Self]=[]
        for block in reservations.sorted(by:{$0.start<$1.start}) where block.end>start && block.start<end {
            let seconds=TimeInterval(buffer*60)
            let stop=min(end,block.start.addingTimeInterval(-seconds))
            if cursor<stop {free.append(Self(cursor,stop))}
            cursor=max(cursor,block.end.addingTimeInterval(seconds))
        }
        if cursor<end {free.append(Self(cursor,end))}
        return free.filter{$0.minutes>0}
    }
}

struct DayOffer:Identifiable {
    let item:AgendaOccurrence
    let basis:[String:Int]
    let desired:Int
    let influence:StudyLength
    var observed:StudyDuration? {influence.observation}
    let slots:[WorkSlot]
    let reason:String
    let missing:Int
    var id:String {item.id}
    var duration:Int {slots.reduce(0){$0+$1.minutes}}
    var moves:Bool {
        guard let first=slots.first else {return false}
        return first.start != item.when || first.end != item.end || item.value.start.minute==nil
    }
    var answer:DayDecision.Answer {
        if slots.count>1 {return .split}
        return duration<desired ? .shortened:.moved
    }
    func changes(in book:Notebook,zone:TimeZone)throws->[AgendaCommand] {
        guard book.calendarBasis==basis,book.lengthForStudy(item)==influence,!item.value.fixed,!item.value.private,
              let series=book.events.first(where:{$0.id==item.entry && $0.version==item.version}),
              let slot=slots.first,moves,slot.minutes>0 else {
            throw CarryIssue.service("changed","Your calendar changed. Check the new times before accepting.")
        }
        let source=item.value.start.timeZone ?? zone
        var draft=AgendaDraft(series,item,scope:.once)
        draft.value.start=AgendaStamp(slot.start,zone:source)
        draft.value.minutes=duration
        if slots.count>1 {
            guard let split=draft.splitCommand(after:slot.minutes,resume:slots[1].start) else {throw CarryIssue.unconfirmed}
            return split
        }
        return [draft.command]
    }
}

struct DayPlan {
    let date:String
    let zone:TimeZone
    let interval:WorkSlot
    let reserved:Int
    let free:Int
    let spare:Int
    let shortage:Int
    let next:String?
    let offers:[DayOffer]
    let review:[AgendaOccurrence]
    let basis:[String:Int]

    init(_ book:Notebook,day:String,zone:TimeZone,now:Date=Date(),requested:Bool=false,
         override:DayPreferences?=nil) {
        let prefs=override ?? book.dayPreferences
        let calendar=Calendar.agenda(zone)
        let dayStart=calendar.fromDay(day) ?? calendar.startOfDay(for:now)
        let dayEnd=calendar.date(byAdding:.day,value:1,to:dayStart) ?? dayStart
        let dateKey=calendar.dayKey(dayStart)
        let work=prefs.studyHours(dayStart,zone:zone,now:now)
        let items=book.events.agenda(in:DateInterval(start:dayStart,end:dayEnd),zone:zone)
        let visible=items.filter(prefs.includes)
        let latest=book.agenda.planHistory ?? []
        let rejected=Set(latest.filter{
            $0.day==dateKey && ($0.answer == .declined || $0.answer == .kept)
        }.map{$0.entry+":"+String($0.index)+":"+String($0.version)})
        let declined:(AgendaOccurrence)->Bool={e in
            !requested && rejected.contains(e.entry+":"+String(e.index)+":"+String(e.version))
        }
        let flexible=visible.filter{prefs.adjustable($0,requested:requested) && !declined($0)}
            .sorted{a,b in
                let left=a.value.due?.instant(deadline:true) ?? Date.distantFuture
                let right=b.value.due?.instant(deadline:true) ?? Date.distantFuture
                if left != right {return left<right}
                if a.value.priority != b.value.priority {return a.value.priority>b.value.priority}
                return (a.when,a.id)<(b.when,b.id)
            }
        let candidates=Set(flexible.map(\.id))
        let fixed=items.filter{$0.blocksTime && !candidates.contains($0.id)}
        let blocks=fixed.map{WorkSlot($0.when,$0.end)}
        let gaps=work.gaps(blocks,buffer:prefs.between)
        let available=gaps.reduce(0){$0+$1.minutes}
        let tasks=(book.account?.spaces ?? []).flatMap{$0.details.tasks}
        let done=Set(tasks.filter(\.done).map(\.id))
        let versions=book.calendarBasis
        var offered:[DayOffer]=[],proposed:[WorkSlot]=[],need=0,lost=0
        for item in flexible {
            let v=item.value
            let influence=book.lengthForStudy(item)
            let desired=influence.minutes ?? (v.kind == .task ? v.estimate:v.minutes)
            need+=desired
            let earliest=max(work.start,v.available?.instant() ?? work.start)
            let deadline=min(work.end,v.due?.instant(deadline:true) ?? work.end)
            // Each offer must still work if every other proposal is declined.
            let others=flexible.filter{$0.id != item.id && $0.blocksTime}.map{WorkSlot($0.when,$0.end)}
            let ranges=work.gaps(blocks+others+proposed,buffer:prefs.between)
                .map{$0.clipped(earliest,deadline)}.filter{$0.minutes>0}
            let total=ranges.reduce(0){$0+$1.minutes}
            var slots:[WorkSlot]=[]
            let why:String
            if !Set(v.needs).isSubset(of:done) {
                why="Finish the prerequisite work first."
            } else if deadline<=earliest {
                why="There is no time left before the deadline or the end of your day."
            } else if let fit=ranges.first(where:{$0.minutes>=desired}) {
                slots=[fit.span(desired)]
                why=v.due != nil ? "Fits before the deadline with breaks protected.":"Fits between your commitments."
            } else if let longest=ranges.max(by:{$0.minutes<$1.minutes}) {
                if v.split,!item.exception,book.events.first(where:{$0.id==item.entry})?.repeating==false,
                   let first=ranges.first(where:{slot in ranges.contains{$0.start>=slot.end && slot.minutes+$0.minutes>=desired}}),
                   let other=ranges.first(where:{$0.start>=first.end && first.minutes+$0.minutes>=desired}) {
                    slots=[first,other.span(desired-first.minutes)]
                    why="Two shorter blocks fit around the reserved time."
                } else {
                    // A shortened block is only an option. The full estimate
                    // and hard deadline survive if the owner chooses it.
                    slots=[longest]
                    why=total>=desired ? "There’s room in total, but no continuous block is long enough.":
                        "Only \(longest.minutes) uninterrupted minutes fit. The rest still needs a time."
                }
            } else {why="No free block fits around your commitments."}
            let short=max(0,desired-slots.reduce(0){$0+$1.minutes})
            lost+=short
            proposed+=slots
            let basis=influence.preference.map{"Your \($0.minutes)-minute study preference. "} ?? ""
            offered.append(DayOffer(item:item,basis:versions,desired:desired,influence:influence,slots:slots,reason:basis+why,missing:short))
        }
        self.date=dateKey;self.zone=zone;self.interval=work;self.basis=versions
        free=available;reserved=max(0,work.minutes-available)
        spare=max(0,available-need)
        shortage=max(max(0,need-available),lost)
        if let commitment=fixed.first(where:{$0.end>now}) {
            next=(prefs.includes(commitment) ? commitment.value.title:"Busy")+" · "+commitment.clock(in:zone)
        } else {next=nil}
        offers=offered
        review=visible
    }
}

extension Notebook {
    var dayPreferences:DayPreferences {agenda.preferences ?? DayPreferences()}
    var calendarBasis:[String:Int] {
        Dictionary(events.filter{$0.removed != true}.map{($0.id,$0.version)},uniquingKeysWith:max)
    }
    mutating func recordChoice(_ offer:DayOffer,day:String,zone:TimeZone,choice:DayDecision.Answer,at:Date=Date(),assistant:MoveApproval?=nil)throws {
        guard calendarBasis==offer.basis,lengthForStudy(offer.item)==offer.influence,dayPreferences.includes(offer.item) else {
            throw CarryIssue.service("changed","Your calendar changed. Review the updated plan first.")
        }
        var record=DayDecision(entry:offer.item.entry,space:offer.item.space,day:day,index:offer.item.index,
            version:offer.item.version,before:offer.item.value.start,after:nil,answer:choice,at:at)
        if choice != .declined && choice != .kept {
            guard choice==offer.answer else {throw CarryIssue.unconfirmed}
            let commands=try offer.changes(in:self,zone:zone)
            var updated=self
            for command in commands {
                let saved=try updated.schedule(command,now:at,checkingSchedule:true,assistant:assistant)
                if saved.id==record.entry {
                    record=DayDecision(id:record.id,entry:record.entry,space:record.space,day:day,index:record.index,
                        version:record.version,before:record.before,after:command.value?.start,answer:choice,at:at,operation:saved.last,
                        original:offer.item.original,reminderLeads:offer.item.value.reminders)
                } else {record.followUp=saved.id}
            }
            self=updated
        }
        agenda.planHistory=Array(((agenda.planHistory ?? [])+[record]).suffix(200))
    }
}
