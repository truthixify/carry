import Foundation

extension DayPreferences {
    func studyHours(_ day:Date,zone:TimeZone,now:Date)->WorkSlot {
        let calendar=Calendar.agenda(zone)
        let start=calendar.startOfDay(for:day)
        func clock(_ minute:Int)->Date {
            if minute>=1440 {return calendar.date(byAdding:.day,value:1,to:start) ?? start}
            return AgendaStamp(day:calendar.dayKey(start),zone:zone.identifier,minute:max(0,minute))
                .instant(adjustGap:true) ?? start
        }
        let nextMinute=Date(timeIntervalSince1970:ceil(now.timeIntervalSince1970/60)*60)
        return WorkSlot(max(clock(begin),nextMinute),clock(finish))
    }
}

// Only the chosen occurrence may move. Each choice must fit at full length
// without counting on another suggested change being accepted.
struct AgendaOpenings:Identifiable {
    let item:AgendaOccurrence
    let zone:TimeZone
    let owner:String
    let device:String?
    let basis:[String:Int]
    let preferences:DayPreferences
    let conflicts:[AgendaOccurrence]
    let busy:Bool
    let needsWork:Bool
    let choices:[WorkSlot]
    var id:String {item.id}

    static func supports(_ item:AgendaOccurrence,in book:Notebook)->Bool {
        item.value.start.minute != nil && book.dayPreferences.adjustable(item,requested:true)
    }

    init?(_ item:AgendaOccurrence,in book:Notebook,zone:TimeZone,now:Date=Date()) {
        guard Self.supports(item,in:book),
              let series=book.events.first(where:{$0.id==item.entry}),
              series.occurrence(item.index,in:zone)==item else {return nil}
        let source=item.value
        let prefs=book.dayPreferences
        let calendar=Calendar.agenda(zone)
        let first=calendar.startOfDay(for:max(item.when,now))
        guard let end=calendar.date(byAdding:.day,value:7,to:first) else {return nil}
        let gap=Double(prefs.between)*60
        // An overdue task may be years old. Only expand the original
        // overlap and the seven-day search window, never the gap between.
        let events=book.events
        func others(_ interval:DateInterval)->[AgendaOccurrence] {
            events.agenda(in:interval,zone:zone).filter{$0.id != item.id && $0.blocksTime}
        }
        let clashes=others(DateInterval(start:item.when,end:item.end))
        guard !clashes.isEmpty else {return nil}
        self.item=item
        self.zone=zone
        owner=book.owner
        device=book.account?.device
        basis=book.calendarBasis
        preferences=prefs
        // Expose no titles or tags from a private event or another project.
        conflicts=clashes.filter{$0.space==item.space && prefs.includes($0)}
        busy=clashes.count>conflicts.count
        let tasks=book.account?.spaces.first{$0.id==item.space}?.details.tasks ?? []
        needsWork = !Set(source.needs).isSubset(of:Set(tasks.filter(\.done).map(\.id)))
        guard !needsWork else {choices=[];return}
        let peers=others(DateInterval(start:first.addingTimeInterval(-gap),end:end.addingTimeInterval(gap)))
        let reserved=peers.map{WorkSlot($0.when.addingTimeInterval(-gap),$0.end.addingTimeInterval(gap))}
        let earliest=source.available?.instant() ?? first
        let latest=source.due?.instant(deadline:true) ?? end
        var result:[WorkSlot]=[]
        for index in 0..<7 {
            guard let day=calendar.date(byAdding:.day,value:index,to:first),day<latest else {break}
            let hours=prefs.studyHours(day,zone:zone,now:now).clipped(earliest,latest)
            guard hours.minutes>=source.minutes else {continue}
            let openings=hours.gaps(reserved,buffer:0).filter{$0.minutes>=source.minutes}
            let options=openings.map { gap in
                let last=gap.end.addingTimeInterval(-Double(source.minutes)*60)
                let start=max(gap.start,min(item.when,last))
                return WorkSlot(start,gap.end).span(source.minutes)
            }
            result += options.sorted {
                abs($0.start.timeIntervalSince(item.when))<abs($1.start.timeIntervalSince(item.when))
            }.prefix(2)
            if result.count>=3 {break}
        }
        choices=Array(result.prefix(3))
    }

    func current(in book:Notebook)->Bool {
        book.owner==owner && book.account?.device==device && book.calendarBasis==basis &&
        book.dayPreferences==preferences &&
        book.events.first(where:{$0.id==item.entry})?.occurrence(item.index,in:zone)==item
    }

    func apply(_ choice:WorkSlot,to book:inout Notebook,now:Date=Date())throws {
        guard choices.contains(choice),current(in:book),
              let fresh=Self(item,in:book,zone:zone,now:now),fresh.choices.contains(choice) else {
            throw CarryIssue.service("changed","Your calendar changed. Check the new times before accepting.")
        }
        let offer=DayOffer(item:item,basis:basis,desired:item.value.minutes,
                           influence:book.lengthForStudy(item),slots:[choice],reason:"",missing:0)
        try book.recordChoice(offer,day:Calendar.agenda(zone).dayKey(item.when),zone:zone,choice:.moved,at:now)
    }
}

extension AgendaCommand {
    func wouldOverlap(in book:Notebook,zone:TimeZone,originalEntry:String)->Bool {
        guard let value,let index,let start=value.start.instant(displayDayIn:zone),
              !(value.kind == .task && value.start.minute==nil) else {return false}
        let window=DateInterval(start:start,end:value.end(from:start,in:zone))
        let events=book.events
        if events.filter({$0.id != originalEntry}).agenda(in:window,zone:zone).contains(where:\.blocksTime) {return true}
        // Compare the edited series with itself after applying this exception
        // or rule. Exclude just the affected date, not every sibling class.
        guard id==originalEntry,let series=events.first(where:{$0.id==id}),series.repeating,
              let changed=try? applying(to:series,undo:nil,operation:id,now:Date()) else {return false}
        return changed.occurrences(in:window,zone:zone).contains{$0.index != index && $0.blocksTime}
    }
}
