import Foundation

enum AgendaKind:String,CaseIterable,Codable {
    case task,`class`,exam,session,routine,rest,busy
    var name:String {
        switch self {
        case .session:return "Study block"
        case .busy:return "Private time"
        case .rest:return "Break"
        default:return rawValue.capitalized
        }
    }
    var symbol:String {
        switch self {
        case .task:return "checklist"
        case .class:return "book"
        case .exam:return "graduationcap"
        case .session:return "timer"
        case .routine:return "repeat"
        case .rest:return "cup.and.saucer"
        case .busy:return "lock"
        }
    }
    var usuallyFixed:Bool {self == .class || self == .exam || self == .busy || self == .rest}
}

struct AgendaSource:Codable,Equatable {
    let calendar,uid:String
    let sequence:Int
    var imported:Int64
    let fingerprint:String
}
struct AgendaValue:Codable,Equatable {
    var kind:AgendaKind
    var title:String
    var goal=""
    var priority=1
    var start:AgendaStamp
    var minutes=45
    var estimate=45
    var available:AgendaStamp?
    var due:AgendaStamp?
    var fixed=false
    var split=false
    var reminders:[Int]=[]
    var rule:AgendaRule?
    var note,task,parent:String?
    var needs:[String]=[]
    var source:AgendaSource?
    var `private`=false

    var problem:String? {
        if title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return "Give this entry a title."}
        if title.utf16.count>240 || goal.utf16.count>1000 {return "Shorten the title or goal."}
        if !(1...10080).contains(minutes) || !(1...40320).contains(estimate) {return "Check the duration and estimate."}
        for stamp in [start,due,available].compactMap({$0}) where stamp.instant()==nil {
            return "Choose a valid local time in "+stamp.zone+". The clock may change that day."
        }
        if let begin=available?.instant(),let end=due?.instant(deadline:true),begin>=end {
            return "Availability must be before the deadline."
        }
        if let rule {
            guard let first=Calendar.civil.fromDay(start.day),rule.date(from:first,index:0)==first,
                  (1...100).contains(rule.interval),
                  (1...10000).contains(rule.count ?? 1),
                  (rule.count==nil || rule.until==nil),rule.until.map({Calendar.civil.fromDay($0) != nil}) ?? true,
                  rule.frequency == .weekly || rule.weekdays.isEmpty,
                  rule.monthEnd != true || rule.frequency == .monthly,
                  rule.weekdays.allSatisfy({(1...7).contains($0)}),Set(rule.weekdays).count==rule.weekdays.count else {return "Check the first day and end of the repeat rule."}
        }
        if !(0...2).contains(priority) || reminders.count>8 || Set(reminders).count != reminders.count ||
            !reminders.allSatisfy({(0...40320).contains($0)}) {return "Check priority and reminders."}
        if needs.count>32 || Set(needs).count != needs.count || parent.map(needs.contains)==true {
            return "Check task dependencies."
        }
        if source != nil && !self.private {return "Imported events stay private."}
        if kind == .busy && !self.private {return "Busy time must be private."}
        if self.private && (task != nil || note != nil || parent != nil || !needs.isEmpty) {
            return "Keep private time separate from linked notes and tasks."
        }
        return nil
    }

    func at(_ start:AgendaStamp)->Self {
        var copy=self
        if let from=Calendar.civil.fromDay(self.start.day),let to=Calendar.civil.fromDay(start.day) {
            let days=Calendar.civil.dateComponents([.day],from:from,to:to).day ?? 0
            copy.available=available?.shifted(days:days)
            copy.due=due?.shifted(days:days)
        }
        copy.start=start
        return copy
    }

    func end(from startDate:Date,in zone:TimeZone)->Date {
        if start.minute==nil {
            return Calendar.agenda(zone).date(byAdding:.day,value:max(1,(minutes+1439)/1440),to:startDate) ?? startDate
        }
        return startDate.addingTimeInterval(Double(minutes)*60)
    }
}

enum AgendaState:String,Codable,CaseIterable {case open,done,skipped,cancelled}
struct AgendaHistory:Codable,Equatable {
    var index:Int
    var original:AgendaStamp
    var at:Int64
    var status:AgendaState
    var next:String
}

struct AgendaOccurrence:Identifiable,Equatable {
    let entry:String
    let space:String
    let index:Int
    let version:Int
    let original:AgendaStamp
    let value:AgendaValue
    let when:Date
    let end:Date
    let progress:AgendaHistory?
    let exception:Bool
    var id:String {entry+"-"+String(index)}
    var state:AgendaState {progress?.status ?? .open}
    var timeChanged:Bool {value.start.instant()==nil && value.start.minute != nil}
    var blocksTime:Bool {state == .open && !(value.start.minute==nil && value.kind == .task)}
    func overlaps(_ other:Self)->Bool {
        id != other.id && blocksTime && other.blocksTime && when<other.end && end>other.when
    }
    func isOverdue(at now:Date)->Bool {
        guard state == .open,let target=value.due?.instant(deadline:true) else {return false}
        return now>=target
    }
}

struct AgendaSeries:Codable,Equatable,Identifiable {
    let id,space:String
    var version=0
    var segments:[AgendaSegment]=[]
    var exceptions:[AgendaSegment]=[]
    var history:[AgendaHistory]=[]
    var changed:Int64=0
    var last:String?
    var removed:Bool?
    var repeating:Bool {segments.first?.value.rule != nil || segments.count>1}

    func occurrence(_ index:Int,in zone:TimeZone)->AgendaOccurrence? {
        guard removed != true,let section=segments.last(where:{$0.index<=index}),
              let original=section.stamp(at:index) else {return nil}
        let moved=exceptions.first{$0.index==index}
        let v=moved?.value ?? section.value.at(original)
        guard let time=v.start.instant(adjustGap:true,displayDayIn:zone) else {return nil}
        return AgendaOccurrence(entry:id,space:space,index:index,version:version,original:original,value:v,
            when:time,end:v.end(from:time,in:zone),progress:history.last{$0.index==index},exception:moved != nil)
    }

    func occurrences(in window:DateInterval,zone:TimeZone)->[AgendaOccurrence] {
        guard removed != true else {return []}
        // Include overnight items, source zones either side of the date line
        // and single exceptions that have moved completely outside the series.
        let lower=Calendar.civil.dayKey(window.start.addingTimeInterval(-9*86400))
        let upper=Calendar.civil.dayKey(window.end.addingTimeInterval(2*86400))
        var indices=Set(exceptions.map(\.index))
        for (n,part) in segments.enumerated() {
            let limit=n+1<segments.count ? segments[n+1].index:100001
            var index=part.firstIndex(onOrAfter:lower,limit:limit)
            while index<limit,let stamp=part.stamp(at:index),stamp.day<=upper {
                indices.insert(index);index+=1
            }
        }
        return indices.compactMap{occurrence($0,in:zone)}.filter{$0.when<window.end && $0.end>window.start}
            .sorted{($0.when,$0.id)<($1.when,$1.id)}
    }
}

extension Array where Element==AgendaSeries {
    func agenda(in window:DateInterval,zone:TimeZone)->[AgendaOccurrence] {
        flatMap{$0.occurrences(in:window,zone:zone)}.sorted{($0.when,$0.id)<($1.when,$1.id)}
    }
}
